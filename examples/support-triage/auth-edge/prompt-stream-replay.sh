# Sourced by protected-replay.sh. Credentials and captured output stay private.
prompt_url=$edge/prompts/ticket-classification/events
json_url=$edge/prompts/ticket-classification
request() {
    prompt_expected_status=$1; shift
    prompt_actual_status=$(curl --noproxy '*' -sS --max-time 5 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@") || return
    if [ "$prompt_actual_status" != "$prompt_expected_status" ]; then
        printf 'Expected prompt replay HTTP %s, got %s\n' "$prompt_expected_status" "$prompt_actual_status" >&2
        return 1
    fi
}
post_ticket() {
    request "$1" -H "@$2" -H "X-Tenant-ID: $3" -H 'Content-Type: application/json' \
        -d "{\"ticket_id\":\"$4\"}" "$5"
}
check_headers() {
    tr -d '\r' < "$1" > "$work/normalized-headers"
    awk -v expected="$2" '
        tolower($0) ~ /^cache-control:/ { cache++; if (tolower($0) != "cache-control: no-store") bad=1 }
        tolower($0) ~ /^x-request-id:/ { ids++; id=$0; sub(/^[^:]*:[[:space:]]*/, "", id); if (id == "" || (expected != "" && id != expected)) bad=1 }
        END { exit !(cache == 1 && ids == 1 && !bad) }
    ' "$work/normalized-headers"
}
problem() {
    id=$(jq -er --argjson status "$1" --arg code "$2" 'select(.status == $status and .type == ("urn:bloodapi:problem:" + $code)) | .requestId | select(type == "string" and length > 0)' "$work/body")
    check_headers "$work/headers" "$id"
    test "$(grep -Eic '^content-type: application/problem\+json$' "$work/normalized-headers")" = 1
    test "$(grep -Eic '^content-type:' "$work/normalized-headers")" = 1
}
wait_marker() {
    timeout 5 sh -c 'while ! tail -c +"$1" "$2" | grep -F -x -q "$3"; do sleep .02; done' sh "$1" "$work/app.log" "$2"
}
log_offset() { offset=$(($(wc -c < "$work/app.log") + 1)); }
check_completions() {
    awk -v expected="$1" '/^PROMPT_SSE completions=[0-9]+$/ {
        value=$0; sub(/^.*=/, "", value)
        seen=1; last=value+0; if (last>expected) bad=1
    } END { exit !(seen && last==expected && !bad) }' "${2:-$work/app.log}"
}
# Read frames directly from curl's unbuffered FIFO, not a completed file. The
# release file cannot exist until a complete, validated partial has arrived.
consume_prompt() {
    ticket=$1; expected=$2; direct=$3; tenant=${4:-acme}
    if [ "$tenant" = other ]; then auth=$work/witness-auth.header; category=technical; urgency=urgent
    else auth=$work/auth.header; category=billing; urgency=normal; fi
    rm -f "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release" "$work/prompt.fifo" "$work/prompt.headers"
    mkfifo "$work/prompt.fifo"
    if [ "$direct" = 1 ]; then
        curl --noproxy '*' -sS -N --max-time 6 --unix-socket "$socket" -D "$work/prompt.headers" \
            -H 'X-BloodAPI-Subject: agent-demo' -H 'X-Request-Id: 0123456789abcdef0123456789abcdef' \
            -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d "{\"ticket_id\":\"$ticket\"}" \
            http://localhost/prompts/ticket-classification/events > "$work/prompt.fifo" &
    else
        curl --noproxy '*' -sS -N --max-time 6 -D "$work/prompt.headers" -H "@$auth" \
            -H 'X-BloodAPI-Subject: forged' -H "X-Tenant-ID: $tenant" -H 'Content-Type: application/json' \
            -d "{\"ticket_id\":\"$ticket\"}" "$prompt_url" > "$work/prompt.fifo" &
    fi
    stream_curl_pid=$!
    event= data= partial=0 terminal=0 comment=0 heartbeats=0
    while IFS= read -r line; do
        line=$(printf '%s' "$line" | tr -d '\r')
        printf '%s\n' "$line" >> "$work/prompt.capture"
        case "$line" in
            'event: '*) test "$terminal" = 0; test -z "$event$data"; test "$comment" = 0; event=${line#event: } ;;
            'data: '*) test -n "$event"; test -z "$data"; test "$comment" = 0; data=${line#data: } ;;
            ':'*) test "$terminal" = 0; test -z "$event$data"; comment=1 ;;
            '')
                if [ "$comment" = 1 ]; then
                    test -z "$event$data"
                    if [ "$expected" = deadline ]; then test "$partial" -gt 0; fi
                    heartbeats=$((heartbeats + 1)); comment=0; continue
                fi
                test "$terminal" = 0
                case "$event" in
                    partial)
                        printf '%s\n' "$data" | jq -e 'type == "object" and keys == ["delta"] and (.delta | type == "string")' >/dev/null
                        partial=$((partial + 1))
                        if [ "$tenant" = acme ] && [ "$ticket" = t-17 ] && [ "$partial" = 1 ]; then
                            test ! -e "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release"
                            : > "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release"
                        fi ;;
                    final)
                        test "$expected" = final
                        test "$partial" -gt 0
                        printf '%s\n' "$data" | jq -e --arg category "$category" --arg urgency "$urgency" 'keys == ["category","outcome","prompt_revision","urgency"] and .outcome == "classified" and .category == $category and .urgency == $urgency and .prompt_revision == "triage-1"' >/dev/null
                        terminal=1 ;;
                    error)
                        case "$expected" in
                            invalid) test "$partial" -gt 0; code=provider-invalid-output ;;
                            deadline) test "$partial" -gt 0; code=deadline-exceeded ;;
                            *) return 1 ;;
                        esac
                        printf '%s\n' "$data" | jq -e --arg code "$code" 'keys == ["code"] and .code == $code' >/dev/null
                        terminal=1 ;;
                    *) return 1 ;;
                esac
                event= data= ;;
            *) return 1 ;;
        esac
    done < "$work/prompt.fifo"
    wait "$stream_curl_pid"; stream_curl_pid=
    test "$terminal" = 1
    test -z "$event$data"
    test "$comment" = 0
    grep -Eiq '^HTTP/[0-9.]+ 200([[:space:]]|$)' "$work/prompt.headers"
    if [ "$direct" = 1 ]; then check_headers "$work/prompt.headers" 0123456789abcdef0123456789abcdef; else check_headers "$work/prompt.headers" ''; fi
    test "$(grep -Eic '^content-type: text/event-stream$' "$work/normalized-headers")" = 1
    test "$(grep -Eic '^content-type:' "$work/normalized-headers")" = 1
}
stage=prompt_stream_preflight
log_offset
request 404 -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$prompt_url?unexpected=1"
problem 404 not-found
post_ticket 404 "$work/auth.header" other t-17 "$prompt_url"
problem 404 not-found
jq -S 'del(.requestId)' "$work/body" > "$work/prompt-stream-cross.json"
post_ticket 404 "$work/auth.header" acme t-999 "$prompt_url"
problem 404 not-found
jq -S 'del(.requestId)' "$work/body" > "$work/prompt-stream-absent.json"
cmp "$work/prompt-stream-cross.json" "$work/prompt-stream-absent.json"
post_ticket 503 "$work/auth.header" acme t-over-budget "$prompt_url"
problem 503 provider-budget-exhausted
request 415 -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: text/plain' -d '{"ticket_id":"t-17"}' "$prompt_url"
problem 415 unsupported-media-type
request 405 -X GET -H "@$work/auth.header" "$prompt_url"
problem 405 method-not-allowed
request 401 -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$prompt_url"
problem 401 invalid-credentials
# No inference or debit may occur before any of the admission checks above.
if tail -c +"$offset" "$work/app.log" | grep -Eq '^PROMPT_SSE attempts=[1-9]'; then exit 1; fi
request 200 -H "@$work/auth.header" "$edge/tenants/acme/usage/self?route=classify"
jq -e '.limit == 8 and .used == 0 and .remaining == 8' "$work/body" >/dev/null
check_completions 0
stage=prompt_stream_proxy_incremental
log_offset
consume_prompt t-17 final 0
wait_marker "$offset" 'PROMPT_SSE attempts=1'
wait_marker "$offset" 'PROMPT_SSE joined=1'
wait_marker "$offset" 'PROMPT_SSE active=0'
wait_marker "$offset" 'PROMPT_SSE completions=1'
check_completions 1
stage=prompt_stream_direct_incremental
log_offset
consume_prompt t-17 final 1
wait_marker "$offset" 'PROMPT_SSE attempts=2'
wait_marker "$offset" 'PROMPT_SSE joined=2'
wait_marker "$offset" 'PROMPT_SSE active=0'
wait_marker "$offset" 'PROMPT_SSE completions=2'
check_completions 2
stage=prompt_stream_invalid
log_offset
consume_prompt t-malformed invalid 0
wait_marker "$offset" 'PROMPT_SSE attempts=3'
wait_marker "$offset" 'PROMPT_SSE joined=3'
wait_marker "$offset" 'PROMPT_SSE active=0'
wait_marker "$offset" 'PROMPT_SSE completions=3'
check_completions 3
log_offset
consume_prompt t-schema invalid 0
wait_marker "$offset" 'PROMPT_SSE attempts=4'
wait_marker "$offset" 'PROMPT_SSE joined=4'
wait_marker "$offset" 'PROMPT_SSE active=0'
wait_marker "$offset" 'PROMPT_SSE completions=4'
check_completions 4
stage=prompt_stream_idle_deadline
log_offset
start_ms=$("$work/prompt-slow-reader" --monotonic-ms)
consume_prompt t-idle deadline 0
end_ms=$("$work/prompt-slow-reader" --monotonic-ms)
idle_ms=$((end_ms - start_ms))
printf 'PROMPT_SSE_OBSERVED idle_ms=%s partials=%s heartbeats=%s\n' "$idle_ms" "$partial" "$heartbeats"
test "$idle_ms" -ge 600
test "$idle_ms" -le 2500
test "$heartbeats" -gt 0
wait_marker "$offset" 'PROMPT_SSE attempts=5'
wait_marker "$offset" 'PROMPT_SSE idle=1'
wait_marker "$offset" 'PROMPT_SSE joined=5'
wait_marker "$offset" 'PROMPT_SSE active=0'
stage=prompt_stream_disconnect
grep -qx 'PROMPT_SSE finals=2' "$work/app.log"
check_completions 4
grep -qx 'PROMPT_SSE idle=1' "$work/app.log"
rm -f "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release" "$work/prompt.fifo"
mkfifo "$work/prompt.fifo"
log_offset
curl --noproxy '*' -sS -N --max-time 6 -H "@$work/auth.header" -H 'X-Tenant-ID: acme' \
    -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$prompt_url" > "$work/prompt.fifo" &
stream_curl_pid=$!
exec 3< "$work/prompt.fifo"
event= data=
while IFS= read -r line <&3; do
    case "$line" in
        'event: '*) event=${line#event: } ;;
        'data: '*) data=${line#data: } ;;
        '') [ "$event" = partial ] && break; event= data= ;;
    esac
done
test "$event" = partial
printf '%s\n' "$data" | jq -e 'keys == ["delta"] and (.delta | type == "string")' >/dev/null
test ! -e "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release"
kill -KILL "$stream_curl_pid"; wait "$stream_curl_pid" 2>/dev/null || :; stream_curl_pid=
exec 3<&-
wait_marker "$offset" 'PROMPT_SSE attempts=6'
wait_marker "$offset" 'PROMPT_SSE cancelled=1'
wait_marker "$offset" 'PROMPT_SSE joined=6'
wait_marker "$offset" 'PROMPT_SSE active=0'
check_completions 4
if tail -c +"$offset" "$work/app.log" | grep -Eq '^PROMPT_SSE (idle=([2-9]|[1-9][0-9]+)|absolute=[1-9]|finals=([3-9]|[1-9][0-9]+))$'; then exit 1; fi
stage=prompt_stream_shared_quota
# The JSON endpoint and streams must debit the same classify bucket.
post_ticket 200 "$work/auth.header" acme t-17 "$json_url"
jq -e '.outcome == "classified" and .category == "billing"' "$work/body" >/dev/null
check_headers "$work/headers" ''
stage=prompt_stream_paused_reader
rm -f "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release" "$work/slow-ready" "$work/slow-resume"
log_offset
"$work/prompt-slow-reader" "$proxy_port" "$work/auth.header" "$work/slow-ready" "$work/slow-resume" "$work/slow.headers" > "$work/slow.body" &
stream_curl_pid=$!
timeout 5 sh -c 'while [ ! -e "$1" ]; do sleep .01; done' sh "$work/slow-ready"
wait_marker "$offset" 'PROMPT_SSE attempts=7'
test ! -e "$work/slow-resume"
: > "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release"
wait_marker "$offset" 'PROMPT_SSE joined=7'
wait_marker "$offset" 'PROMPT_SSE active=0'
wait_marker "$offset" 'PROMPT_SSE completions=5'
check_completions 5
: > "$work/slow-resume"
wait "$stream_curl_pid"; stream_curl_pid=
check_headers "$work/slow.headers" ''
test "$(grep -Eic '^content-type: text/event-stream$' "$work/normalized-headers")" = 1
test "$(grep -Eic '^content-type:' "$work/normalized-headers")" = 1
awk -v partial="$work/slow.partial" -v final="$work/slow.final" '
    /^event: / { if (event != "" || data != "" || terminal) bad=1; event=substr($0,8); next }
    /^data: / { if (event == "" || data != "") bad=1; data=substr($0,7); next }
    /^:/ { if (terminal || event != "" || data != "") bad=1; comment=1; next }
    /^$/ {
        if (comment && event == "" && data == "") { comment=0; next }
        if (event == "partial" && data != "" && !terminal) { count++; print data > partial }
        else if (event == "final" && data != "" && count > 0 && !terminal) { terminal=1; print data > final }
        else bad=1
        event=""; data=""; next
    }
    { bad=1 }
    END { exit !(count > 0 && terminal && !bad && event == "" && data == "" && !comment) }
' "$work/slow.body"
jq -se 'length > 0 and all(.[]; keys == ["delta"] and (.delta | type == "string"))' "$work/slow.partial" >/dev/null
jq -e 'keys == ["category","outcome","prompt_revision","urgency"] and .outcome == "classified" and .category == "billing" and .urgency == "normal" and .prompt_revision == "triage-1"' "$work/slow.final" >/dev/null
request 200 -H "@$work/auth.header" "$edge/tenants/acme/usage/self?route=classify"
jq -e '.limit == 8 and .used == 8 and .remaining == 0' "$work/body" >/dev/null
# The JSON debit and seven stream debits exhaust the shared bucket.
log_offset
post_ticket 429 "$work/auth.header" acme t-17 "$prompt_url"
problem 429 quota-exhausted
awk 'tolower($0) ~ /^retry-after:/ { count++; value=substr($0,index($0,":")+1); sub(/^[ \t]*/, "", value); sub(/[ \t]*$/, "", value); if (value ~ /^[0-9]+$/ && value+0 > 0) ok=1 } END { exit !(count == 1 && ok) }' "$work/normalized-headers"
if tail -c +"$offset" "$work/app.log" | grep -Eq '^PROMPT_SSE attempts=([89]|[1-9][0-9]+)'; then exit 1; fi
check_completions 5
stage=prompt_stream_witness_tenant
request 200 -H "@$work/witness-auth.header" "$edge/tenants/other/usage/self?route=classify"
jq -e '.used == 0' "$work/body" >/dev/null
log_offset
consume_prompt t-17 final 0 other
wait_marker "$offset" 'PROMPT_SSE attempts=8'
wait_marker "$offset" 'PROMPT_SSE joined=8'
wait_marker "$offset" 'PROMPT_SSE active=0'
wait_marker "$offset" 'PROMPT_SSE completions=6'
check_completions 6
request 200 -H "@$work/witness-auth.header" "$edge/tenants/other/usage/self?route=classify"
jq -e '.used == 1' "$work/body" >/dev/null
stage=prompt_stream_absolute_deadline
log_offset
start_ms=$("$work/prompt-slow-reader" --monotonic-ms)
consume_prompt t-absolute deadline 0 other
end_ms=$("$work/prompt-slow-reader" --monotonic-ms)
absolute_ms=$((end_ms - start_ms))
printf 'PROMPT_SSE_OBSERVED absolute_ms=%s partials=%s heartbeats=%s\n' "$absolute_ms" "$partial" "$heartbeats"
test "$partial" -ge 2
test "$absolute_ms" -ge 850
test "$absolute_ms" -le 2500
# Allow scheduling and verifier overhead to differ between the two requests.
test "$((absolute_ms + 400))" -gt "$idle_ms"
wait_marker "$offset" 'PROMPT_SSE attempts=9'
wait_marker "$offset" 'PROMPT_SSE absolute=1'
wait_marker "$offset" 'PROMPT_SSE joined=9'
wait_marker "$offset" 'PROMPT_SSE active=0'
check_completions 6
request 200 -H "@$work/witness-auth.header" "$edge/tenants/other/usage/self?route=classify"
jq -e '.used == 2' "$work/body" >/dev/null
request 200 -H "@$work/auth.header" "$edge/tenants/acme/usage/self?route=classify"
jq -e '.limit == 8 and .used == 8 and .remaining == 0' "$work/body" >/dev/null
kill -TERM "$app_pid"
wait "$app_pid"; app_pid=
test ! -e "${socket%/*}"
stage=prompt_stream_private_unavailable
post_ticket 502 "$work/auth.header" acme t-17 "$prompt_url"
problem 502 unavailable
awk '/^PROMPT_SSE attempts=/ { value=$0; sub(/^.*=/, "", value); if (value+0 > 9) bad=1; last=value } END { exit !(last == 9 && !bad) }' "$work/app.log"
awk '/^PROMPT_SSE joined=/ { value=$0; sub(/^.*=/, "", value); if (value+0 > 9) bad=1; last=value } END { exit !(last == 9 && !bad) }' "$work/app.log"
check_completions 6
printf '%s\n' 'fixture-internal-note' 'fixture-never-egress-secret' 'fixture-upstream-error-canary' "$token" "$witness" "$client_secret" "$witness_secret" > "$work/prompt-redactions"
if grep -F -f "$work/prompt-redactions" "$work/prompt.capture" "$work/slow.body" "$work/app.log" "$work/nginx.log" >/dev/null; then
    echo 'Prompt stream output leaked a protected fixture value' >&2; exit 1
fi
socket=
# A separate listener and proxy keep the ordinary quota observations intact.
# This case observes nginx's downstream write timeout, not the native writer.
stage=prompt_stream_stress_restart
kill -TERM "$proxy_pid"
timeout 10 tail --pid="$proxy_pid" -f /dev/null
wait "$proxy_pid"; proxy_pid=
rm -f "$BLOODAPI_PROMPT_SSE_CONTROL_DIR/release" "$work/stress-ready" "$work/stress-resume"
TMPDIR="$work/public" "$work/protected-listener" 'http://hydra:4444/' >"$work/stress-app.log" 2>&1 & app_pid=$!
n=0
until grep -q '^UNIX /tmp/bloodapi-[0-9a-f]*/app.sock$' "$work/stress-app.log"; do
    if ! kill -0 "$app_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/stress-app.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
socket=$(sed -n 's/^UNIX //p' "$work/stress-app.log")
sh "$here/protected-gateway-nginx.sh" "$socket" "$proxy_port" "$decision_url" | awk '
    /^error_log error.log warn;/ { print "error_log stress-error.log info;"; next }
    /listen 127\.0\.0\.1:/ { sub(/sndbuf=4096;/, "sndbuf=1024;") }
    { print; if ($0 ~ /location @verified_prompt_stream \{/) print "            send_timeout 1s;" }
' > "$work/nginx.conf"
"$nginx" -p "$work/" -c "$work/nginx.conf" -g 'daemon off;' >"$work/stress-nginx.log" 2>&1 & proxy_pid=$!
n=0
until lsof -nP -a -p "$proxy_pid" -iTCP@127.0.0.1:"$proxy_port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; do
    if ! kill -0 "$proxy_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/stress-nginx.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
"$work/prompt-slow-reader" "$proxy_port" "$work/auth.header" "$work/stress-ready" "$work/stress-resume" "$work/stress.headers" t-stress > "$work/stress.body" 2> "$work/stress-reader.err" &
stream_curl_pid=$!
stage=prompt_stream_stress_reader_ready
timeout 5 sh -c 'while [ ! -e "$1" ]; do sleep .01; done' sh "$work/stress-ready"
grep -Eq '^STRESS_RECV_WINDOW=[1-9][0-9]*$' "$work/stress-reader.err"
grep -Eq '^STRESS_RCVBUF=[1-9][0-9]*$' "$work/stress-reader.err"
stage=prompt_stream_stress_attempt
timeout 5 sh -c 'while ! grep -q "^PROMPT_SSE attempts=1$" "$1"; do sleep .02; done' sh "$work/stress-app.log"
stage=prompt_stream_stress_proxy_write_timeout
if ! timeout 8 sh -c 'while ! grep -Eq '"'"'client timed out .*while sending (response )?to client.*request: "POST /prompts/ticket-classification/events HTTP/1\.[01]"'"'"' "$1"; do sleep .02; done' sh "$work/stress-error.log"; then
    echo 'No nginx downstream write-timeout observed under the bounded paused-reader fixture' >&2
    exit 1
fi
stage=prompt_stream_stress_join
timeout 5 sh -c 'while ! grep -q "^PROMPT_SSE joined=1$" "$1"; do sleep .02; done' sh "$work/stress-app.log"
# Ignore the initial zero; require an observed admission followed by release.
timeout 5 sh -c 'while ! awk "/^PROMPT_SSE active=1$/ { admitted=1 } admitted && /^PROMPT_SSE active=0$/ { found=1 } END { exit !found }" "$1"; do sleep .02; done' sh "$work/stress-app.log"
stage=prompt_stream_stress_eof
test ! -e "$work/stress-resume"
: > "$work/stress-resume"
wait "$stream_curl_pid"; stream_curl_pid=
# HTTP framing is not the success condition. The reader did not receive an SSE final.
grep -q '^event: partial$' "$work/stress.body"
if grep -q '^event: final$' "$work/stress.body"; then exit 1; fi
test "$(wc -c < "$work/stress.body")" -le 32768
check_headers "$work/stress.headers" ''
test "$(grep -Eic '^content-type: text/event-stream$' "$work/normalized-headers")" = 1
if grep -F -f "$work/prompt-redactions" "$work/stress.body" "$work/stress-app.log" "$work/stress-nginx.log" "$work/stress-error.log" >/dev/null; then
    echo 'Prompt stress output leaked a protected fixture value' >&2; exit 1
fi
kill -TERM "$app_pid"
wait "$app_pid"; app_pid=
test ! -e "${socket%/*}"
awk '/^PROMPT_SSE attempts=/ { value=$0; sub(/^.*=/, "", value); if (value+0 > 1) bad=1; last=value } END { exit !(last == 1 && !bad) }' "$work/stress-app.log"
check_completions 0 "$work/stress-app.log"
socket=
echo 'PASS protected prompt stream admission, incremental delivery, invalid output, cancellation, shared quota and nginx downstream write timeout'
