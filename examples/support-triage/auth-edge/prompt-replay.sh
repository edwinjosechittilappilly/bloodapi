# Sourced by protected-replay.sh after the private listener and clients start.
# Keep synthetic credential patterns in a private file, never process arguments.
printf '%s\n' 'fixture-internal-note' 'fixture-never-egress-secret' 'fixture-upstream-error-canary' \
    'fixture:malformed-output' 'My invoice is incorrect' 'The printer will not connect' "$token" "$witness" "$client_secret" "$witness_secret" > "$work/redaction-patterns"
safe_outputs() {
    for file in "$work/body" "$work/headers" "$work/app.log" "$work/nginx.log" "$work/error.log" "$work/access.log" "$work/prompt-mismatch/nginx.log" "$work/prompt-mismatch/error.log" "$work/prompt-mismatch/access.log" "$work/hydra.log" "$work/verifier.log"; do
        [ -f "$file" ] || continue
        if grep -F -q -f "$work/redaction-patterns" "$file"; then
            printf 'Prompt replay: stage=%s redaction=failed\n' "$stage" >&2
            return 1
        fi
    done
}
request() {
    code=$(curl --noproxy '*' -sS --max-time 3 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@") || {
        printf 'Prompt replay: stage=%s transport=failed\n' "$stage" >&2; return 1
    }
    printf 'Prompt replay: stage=%s status=%s\n' "$stage" "$code" >&2
    safe_outputs || return 1
    printf '%s' "$code"
}
problem() {
    grep -iq '^Content-Type: application/problem+json' "$work/headers"
    jq -e --argjson status "$1" --arg kind "urn:bloodapi:problem:$2" '.status == $status and .type == $kind and (.requestId | type == "string" and length > 0)' "$work/body" >/dev/null
    id=$(jq -r '.requestId' "$work/body")
    test "$(awk 'tolower($1) == "x-request-id:" { gsub("\r", "", $2); print $2 }' "$work/headers")" = "$id"
}
classify() {
    request -H "@$1" -H "X-Tenant-ID: $2" -H 'Content-Type: application/json' -d "{\"ticket_id\":\"$3\"}" "$edge/prompts/ticket-classification"
}
usage() {
    request -H "@$1" "$edge/tenants/$2/usage/self?route=$3"
}
generated_classify() {
    BLOOD="$blood" PROTECTED_ORACLE_CACHE="$work/oracle-cache" PROTECTED_ORACLE_REDACTION_PATTERNS="$work/redaction-patterns" sh "$root/examples/support-triage/typed-http/native-oracle/protected-replay.sh" \
        "$work/prompt-openapi.json" "$edge" "$@"
    safe_outputs
}
audit() {
    known=$(grep -c '^prompt revision=triage-1 model=synthetic-v1 input_tokens=0 output_tokens=0$' "$work/app.log" || :)
    missing=$(grep -c '^prompt revision=triage-1 model=synthetic-v1 usage=missing$' "$work/app.log" || :)
    total=$(grep -c '^prompt revision=' "$work/app.log" || :)
    test "$known" = "$1" && test "$missing" = "$2" && test "$total" = "$(( $1 + $2 ))"
}
url=$edge/prompts/ticket-classification
stage=prompt_readiness
test "$(request "$edge/health/ready")" = 200
test "$(cat "$work/body")" = ready
stage=prompt_allowlist
for method in POST GET; do
    status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -D "$work/decision.headers" -w '%{http_code}' \
        -H "@$work/auth.header" -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
        -H 'X-Forwarded-Uri: /prompts/ticket-classification' -H "X-Forwarded-Method: $method" "$decision_url")
    printf 'Prompt replay: stage=%s status=%s\n' "$stage" "$status" >&2
    if [ "$method" = POST ]; then
        test "$status" = 200
        grep -iq "^X-BloodAPI-Decision-Method: POST$(printf '\r')\$" "$work/decision.headers"
    else
        test "$status" != 200
    fi
done
stage=prompt_method_mismatch
mismatch_port=$("$work/listener" free-port 2>&1)
mkdir "$work/prompt-mismatch"
sh "$here/protected-gateway-nginx.sh" "$socket" "$mismatch_port" "$decision_url" | awk '
    /location = \/prompts\/ticket-classification \{/ { prompt = 1 }
    /location @verification_unavailable \{/ {
        print
        print "            add_header X-Fixture-Decision-Status $fixture_decision_status always;"
        print "            add_header X-Fixture-Decision-Method $verified_method always;"
        next
    }
    prompt && /auth_request_set \$verified_method / {
        print
        print "            auth_request_set $fixture_decision_status $upstream_status;"
        next
    }
    prompt && /^        }/ { prompt = 0 }
    /location = \/_bloodapi_auth \{/ { auth = 1 }
    auth && /proxy_set_header X-Forwarded-Uri / {
        print "            proxy_set_header X-Forwarded-Uri /tenants/acme/usage/self?route=classify;"
        next
    }
    auth && /proxy_set_header X-Forwarded-Method / {
        print "            proxy_set_header X-Forwarded-Method GET;"
        next
    }
    auth && /^        }/ { auth = 0 }
    { print }
' > "$work/prompt-mismatch/nginx.conf"
"$nginx" -t -p "$work/prompt-mismatch/" -c "$work/prompt-mismatch/nginx.conf"
"$nginx" -p "$work/prompt-mismatch/" -c "$work/prompt-mismatch/nginx.conf" -g 'daemon off;' >"$work/prompt-mismatch/nginx.log" 2>&1 & mismatch_pid=$!
n=0
until lsof -nP -a -p "$mismatch_pid" -iTCP@127.0.0.1:"$mismatch_port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; do
    if ! kill -0 "$mismatch_pid" 2>/dev/null || [ "$n" -ge 120 ]; then echo 'Prompt mismatch gateway failed' >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' \
    -d '{"ticket_id":"t-17"}' "http://127.0.0.1:$mismatch_port/prompts/ticket-classification")" = 503
problem 503 verification-unavailable
awk '
    tolower($1) == "x-fixture-decision-status:" { status_count++; gsub("\r", "", $2); status = $2 }
    tolower($1) == "x-fixture-decision-method:" { method_count++; gsub("\r", "", $2); method = $2 }
    END { exit !(status_count == 1 && status == "200" && method_count == 1 && method == "GET") }
' "$work/headers"
kill -TERM "$mismatch_pid"
wait "$mismatch_pid"
mismatch_pid=
audit 0 0
stage=prompt_method_rejection
for method in GET PUT PATCH DELETE OPTIONS; do
    test "$(request -X "$method" -H "@$work/auth.header" -H 'X-Tenant-ID: acme' "$url")" = 405
    problem 405 method-not-allowed
    awk 'tolower($1) == "allow:" { count++; gsub("\r", "", $2); if ($2 == "POST") ok=1 } END { exit !(count == 1 && ok) }' "$work/headers"
done
test "$(curl --noproxy '*' -sS --max-time 3 -I -o /dev/null -D "$work/headers" -w '%{http_code} %{size_download}' \
    -H "@$work/auth.header" -H 'X-Tenant-ID: acme' "$url")" = '405 0'
awk 'tolower($1) == "allow:" { count++; gsub("\r", "", $2); if ($2 == "POST") ok=1 } tolower($1) == "x-request-id:" { ids++; gsub("\r", "", $2); if ($2 != "") id=1 } END { exit !(count == 1 && ok && ids == 1 && id) }' "$work/headers"
safe_outputs
audit 0 0
stage=prompt_auth_and_binding
test "$(request -H 'X-BloodAPI-Subject: agent-demo' -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 401
problem 401 invalid-credentials
test "$(request -H 'Authorization: Bearer invalid-synthetic-token' -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 401
problem 401 invalid-credentials
test "$(request -H 'X-Tenant-ID: acme' -H 'X-Tenant-ID: other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 401
problem 401 invalid-credentials
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'x-tenant-id: other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422 invalid-input
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422 invalid-input
jq -e '.errors == [{"code":"invalid_value","in":"header","name":"X-Tenant-ID"}]' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422 invalid-input
generated_classify "$work/auth.header" 'acme,other' t-17 422 urn:bloodapi:problem:invalid-input
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":42}' "$url")" = 422
problem 422 invalid-input
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{}' "$url")" = 422
problem 422 invalid-input
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":' "$url")" = 400
problem 400 invalid-json
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: text/plain' -d '{"ticket_id":"t-17"}' "$url")" = 415
problem 415 unsupported-media-type
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17","provider":"override"}' "$url")" = 422
problem 422 invalid-input
test "$(request --path-as-is -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$edge/prompts//ticket-classification")" = 404
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url?extra=1")" = 404
audit 0 0
stage=prompt_scope
test "$(request -H "@$work/witness-auth.header" -H 'X-BloodAPI-Subject: agent-demo' -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 404
problem 404 not-found
jq -S 'del(.requestId)' "$work/body" > "$work/prompt-cross.json"
generated_classify "$work/auth.header" other t-17 404 urn:bloodapi:problem:not-found
test "$(classify "$work/auth.header" acme t-999)" = 404
problem 404 not-found
jq -S 'del(.requestId)' "$work/body" > "$work/prompt-absent.json"
cmp "$work/prompt-cross.json" "$work/prompt-absent.json"
test "$(classify "$work/witness-auth.header" other t-99)" = 503
problem 503 service-unavailable
audit 0 0
stage=prompt_usage_initial
test "$(usage "$work/auth.header" acme classify)" = 200
jq -e '.limit == 8 and .used == 0 and .remaining == 8 and (.resets_at | type == "string" and endswith("T00:00:00Z"))' "$work/body" >/dev/null
reset=$(jq -r '.resets_at' "$work/body")
test "$(usage "$work/auth.header" acme evaluate)" = 200
jq -e '.used == 0' "$work/body" >/dev/null
stage=prompt_classified
generated_classify "$work/auth.header" acme t-17 200 billing
audit 1 0
safe_outputs
stage=prompt_review
generated_classify "$work/auth.header" acme t-18 200 review_required
audit 1 1
stage=prompt_failures
n=1
for spec in 't-malformed 502 provider-invalid-output' 't-schema 502 provider-invalid-output' 't-refusal 502 provider-refused' 't-timeout 504 provider-timeout' 't-unavailable 503 provider-unavailable' 't-budget 503 provider-budget-exhausted'; do
    set -- $spec
    generated_classify "$work/auth.header" acme "$1" "$2" "urn:bloodapi:problem:$3"
    n=$((n + 1)); audit 1 "$n"
done
stage=prompt_quota
test "$(usage "$work/auth.header" acme classify)" = 200
jq -e --arg reset "$reset" '.limit == 8 and .used == 8 and .remaining == 0 and .resets_at == $reset' "$work/body" >/dev/null
test "$(classify "$work/auth.header" acme t-17)" = 429
problem 429 quota-exhausted
awk 'tolower($0) ~ /^retry-after:/ { count++; value=substr($0,index($0,":")+1); sub(/\r$/, "", value); sub(/^[ \t]*/, "", value); sub(/[ \t]*$/, "", value); if (value ~ /^[0-9]+$/ && value+0 > 0) ok=1 } END { exit !(count == 1 && ok) }' "$work/headers"
audit 1 7
test "$(classify "$work/auth.header" acme t-18)" = 429
problem 429 quota-exhausted
audit 1 7
test "$(usage "$work/auth.header" acme evaluate)" = 200
jq -e '.used == 0' "$work/body" >/dev/null
stage=prompt_independent_consumer
"$work/prompt-consumer" "$proxy_port" "$work/witness-auth.header"
audit 1 8
safe_outputs
stage=prompt_verifier_outage
issuer_suspend_verifier
test "$(classify "$work/auth.header" acme t-17)" = 503
problem 503 verification-unavailable
audit 1 8
stage=prompt_cleanup
timeout 5 "$issuer_engine" logs "$issuer_hydra" > "$work/hydra.log" 2>&1
timeout 5 "$issuer_engine" logs "$issuer_verifier" > "$work/verifier.log" 2>&1
safe_outputs
kill -TERM "$app_pid"
wait "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
audit 1 8
safe_outputs
echo 'PASS real-ingress synthetic prompt classification, metering, redaction and cleanup'
