# Sourced by protected-replay.sh after private listener and synthetic clients start.
request() {
    code=$(curl --noproxy '*' -sS --max-time 3 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@") || {
        printf 'Core replay: stage=%s transport=failed\n' "$stage" >&2
        return 1
    }
    printf 'Core replay: stage=%s status=%s\n' "$stage" "$code" >&2
    printf '%s' "$code"
}
problem() {
    if ! jq -e --argjson status "$1" '.status == $status and (.requestId | type == "string" and length > 0)' "$work/body" >/dev/null; then
        printf 'Core replay: stage=%s problem=invalid\n' "$stage" >&2
        return 1
    fi
    id=$(jq -r '.requestId' "$work/body")
    if [ "$(awk 'BEGIN { IGNORECASE=1 } tolower($1) == "x-request-id:" { gsub("\r", "", $2); print $2 }' "$work/headers")" != "$id" ]; then
        printf 'Core replay: stage=%s correlation=invalid\n' "$stage" >&2
        return 1
    fi
}
evaluate() {
    request -H "@$1" -H "X-Tenant-ID: $2" -H 'Content-Type: application/json' -d "{\"ticket_id\":\"$3\"}" "$edge/decisions/ticket-routing/evaluate"
}
usage() {
    request -H "@$1" "$edge/tenants/$2/usage/self?route=evaluate"
}
stage=readiness
test "$(request "$edge/health/ready")" = 200
test "$(cat "$work/body")" = ready
stage=verifier_allowlist
# The verifier must authorize the exact original method, not the auth subrequest's GET.
for spec in 'POST /decisions/ticket-routing/evaluate' 'POST /tenants/acme/exports' 'GET /tenants/acme/usage/self?route=evaluate'; do
    method=${spec%% *}; path=${spec#* }
    status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -D "$work/decision.headers" -w '%{http_code}' \
        -H "@$work/auth.header" -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
        -H "X-Forwarded-Uri: $path" -H "X-Forwarded-Method: $method" "$decision_url")
    printf 'Core replay: stage=%s status=%s\n' "$stage" "$status" >&2
    test "$status" = 200
    grep -iq "^X-BloodAPI-Decision-Method: $method$(printf '\r')\$" "$work/decision.headers"
done
status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -w '%{http_code}' \
    -H "@$work/auth.header" -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
    -H 'X-Forwarded-Uri: /decisions/ticket-routing/evaluate' -H 'X-Forwarded-Method: GET' "$decision_url")
printf 'Core replay: stage=%s status=%s\n' "$stage" "$status" >&2
test "$status" != 200
stage=method_mismatch_setup
# Prove that an authenticated but mismatched verifier method cannot enter the
# composed decision hop. This second gateway differs only in its auth request:
# Ory sees a real allowed GET while the incoming operation remains POST.
status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -D "$work/decision.headers" -w '%{http_code}' \
    -H "@$work/auth.header" -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
    -H 'X-Forwarded-Uri: /tenants/acme/usage/self?route=evaluate' -H 'X-Forwarded-Method: GET' "$decision_url")
printf 'Core replay: stage=%s status=%s\n' "$stage" "$status" >&2
test "$status" = 200
grep -iq "^X-BloodAPI-Decision-Method: GET$(printf '\r')\$" "$work/decision.headers"
grep -iq "^X-BloodAPI-Subject: agent-demo$(printf '\r')\$" "$work/decision.headers"
mismatch_port=$("$work/listener" free-port 2>&1)
mkdir "$work/mismatch"
 sh "$here/protected-gateway-nginx.sh" "$socket" "$mismatch_port" "$decision_url" | awk '
     /location = \/decisions\/ticket-routing\/evaluate \{/ { decision = 1 }
     /location @verification_unavailable \{/ {
         print
         print "            add_header X-Fixture-Decision-Status $fixture_decision_status always;"
         print "            add_header X-Fixture-Decision-Method $verified_method always;"
         next
     }
     decision && /auth_request_set \$verified_method / {
         print
         print "            auth_request_set $fixture_decision_status $upstream_status;"
         next
     }
     decision && /^        }/ { decision = 0 }
     /location = \/_bloodapi_auth \{/ { auth = 1 }
    auth && /proxy_set_header X-Forwarded-Uri / {
        print "            proxy_set_header X-Forwarded-Uri /tenants/acme/usage/self?route=evaluate;"
        next
    }
    auth && /proxy_set_header X-Forwarded-Method / {
        print "            proxy_set_header X-Forwarded-Method GET;"
        next
    }
    auth && /^        }/ { auth = 0 }
    { print }
' > "$work/mismatch/nginx.conf"
"$nginx" -t -p "$work/mismatch/" -c "$work/mismatch/nginx.conf"
"$nginx" -p "$work/mismatch/" -c "$work/mismatch/nginx.conf" -g 'daemon off;' >"$work/mismatch/nginx.log" 2>&1 & mismatch_pid=$!
n=0
until lsof -nP -a -p "$mismatch_pid" -iTCP@127.0.0.1:"$mismatch_port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; do
    if ! kill -0 "$mismatch_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/mismatch/nginx.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
stage=method_mismatch_response
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' \
    -d '{"ticket_id":"t-17"}' "http://127.0.0.1:$mismatch_port/decisions/ticket-routing/evaluate")" = 503
stage=method_mismatch_problem
problem 503
stage=method_mismatch_telemetry
if ! awk '
    tolower($1) == "x-fixture-decision-status:" { status_count++; gsub("\r", "", $2); status = $2 }
    tolower($1) == "x-fixture-decision-method:" { method_count++; gsub("\r", "", $2); method = $2 }
    END { exit !(status_count == 1 && status == "200" && method_count == 1 && method == "GET") }
' "$work/headers"; then
    echo 'Core replay: stage=method_mismatch_telemetry verification=failed' >&2
    exit 1
fi
stage=method_mismatch_shutdown
kill -TERM "$mismatch_pid"
wait "$mismatch_pid"
mismatch_pid=
stage=credential_and_selector
url=$edge/decisions/ticket-routing/evaluate
test "$(request -H 'X-BloodAPI-Subject: agent-demo' -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 401
problem 401
test "$(request -H 'Authorization: Bearer invalid-synthetic-token' -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 401
problem 401
test "$(request -H 'X-Tenant-ID: acme' -H 'X-Tenant-ID: other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 401
problem 401
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'X-Tenant-ID: other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme,other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 422
problem 422
stage=concealment
test "$(evaluate "$work/auth.header" other t-17)" = 404
problem 404
jq -S 'del(.requestId)' "$work/body" > "$work/cross.json"
test "$(evaluate "$work/auth.header" acme t-99)" = 404
problem 404
jq -S 'del(.requestId)' "$work/body" > "$work/absent.json"
cmp "$work/cross.json" "$work/absent.json"
stage=initial_usage
test "$(usage "$work/auth.header" acme)" = 200
jq -e '.limit == 1 and .used == 0 and .remaining == 1 and (.resets_at | type == "string" and endswith("T00:00:00Z"))' "$work/body" >/dev/null
reset=$(jq -r '.resets_at' "$work/body")
test "$(date -u -d "$reset" +%u)" = 1
test "$(date -u -d "$reset" +%s)" -gt "$(date -u +%s)"
stage=canonical_target
# nginx normalizes repeated slashes for location matching; only the exact
# original request target may reach the decision hop or debit its meter.
test "$(request --path-as-is -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' \
    -d '{"ticket_id":"t-17"}' "$edge/decisions//ticket-routing/evaluate")" = 404
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' \
    -d '{"ticket_id":"t-17"}' "$url?unexpected=1")" = 404
test "$(usage "$work/auth.header" acme)" = 200
jq -e --arg reset "$reset" '.limit == 1 and .used == 0 and .remaining == 1 and .resets_at == $reset' "$work/body" >/dev/null
stage=decision_allowance
test "$(request -H "@$work/auth.header" -H 'X-BloodAPI-Subject: forged' -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$url")" = 200
jq -e '.outcome == "route" and .queue == "billing" and .decision_version == "1"' "$work/body" >/dev/null
test "$(usage "$work/auth.header" acme)" = 200
jq -e --arg reset "$reset" '.limit == 1 and .used == 1 and .remaining == 0 and .resets_at == $reset' "$work/body" >/dev/null
stage=quota_exhaustion
for ticket in t-17 t-18; do
    stage=quota_exhaustion_$ticket
    test "$(evaluate "$work/auth.header" acme "$ticket")" = 429
    problem 429
    jq -e '.type == "urn:bloodapi:problem:quota-exhausted"' "$work/body" >/dev/null
    awk 'tolower($0) ~ /^retry-after:/ {
        count++
        value = substr($0, index($0, ":") + 1)
        sub(/\r$/, "", value)
        sub(/^[ \t]*/, "", value)
        sub(/[ \t]*$/, "", value)
        if (value ~ /^[0-9]+$/ && value + 0 > 0) ok=1
    } END { exit !(count == 1 && ok) }' "$work/headers"
done
test "$(usage "$work/auth.header" acme)" = 200
jq -e --arg reset "$reset" '.used == 1 and .remaining == 0 and .resets_at == $reset' "$work/body" >/dev/null
stage=independent_consumer
"$work/core-consumer" "$proxy_port" "$work/witness-auth.header"
stage=export
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"source":"fixture"}' "$edge/tenants/acme/exports")" = 200
jq -e '.exported == 1' "$work/body" >/dev/null
stage=verifier_outage
issuer_suspend_verifier
test "$(request "$edge/health/ready")" = 503
problem 503
test "$(evaluate "$work/auth.header" acme t-17)" = 503
problem 503
stage=terminal_counts
kill -TERM "$app_pid"
wait "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
grep -q '^COUNTERS decisions=2 judgments=0$' "$work/app.log"
echo 'PASS composed real-ingress authorization, quota, decision and cleanup'
