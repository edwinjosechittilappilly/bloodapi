# Sourced by protected-replay.sh. Credentials and captured output stay private.
prompt_url=$edge/prompts/ticket-classification/events
json_url=$edge/prompts/ticket-classification
request() {
    curl --noproxy '*' -sS --max-time 5 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@"
}
post_ticket() {
    request -H "@$1" -H "X-Tenant-ID: $2" -H 'Content-Type: application/json' \
        -d "{\"ticket_id\":\"$3\"}" "$4"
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
    timeout 5 sh -c 'tail -c +"$1" -f "$2" | grep -qm1 -F -x "$3"' sh "$1" "$work/app.log" "$2"
}
log_offset() { offset=$(($(wc -c < "$work/app.log") + 1)); }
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
    event= data= partial=0 terminal=0 comment=0
    while IFS= read -r line; do
        line=$(printf '%s' "$line" | tr -d '\r')
        printf '%s\n' "$line" >> "$work/prompt.capture"
        case "$line" in
            'event: '*) test "$terminal" = 0; test -z "$event$data"; test "$comment" = 0; event=${line#event: } ;;
            'data: '*) test -n "$event"; test -z "$data"; test "$comment" = 0; data=${line#data: } ;;
            ':'*) test "$terminal" = 0; test -z "$event$data"; comment=1 ;;
            '')
                if [ "$comment" = 1 ]; then test -z "$event$data"; comment=0; continue; fi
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
                        case "$expected" in invalid) test "$partial" -gt 0; code=provider-invalid-output ;; deadline) code=deadline-exceeded ;; *) return 1 ;; esac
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
test "$(post_ticket "$work/auth.header" other t-17 "$prompt_url")" = 404
problem 404 not-found
jq -S 'del(.requestId)' "$work/body" > "$work/prompt-stream-cross.json"
test "$(post_ticket "$work/auth.header" acme t-999 "$prompt_url")" = 404
problem 404 not-found
jq -S 'del(.requestId)' "$work/body" > "$work/prompt-stream-absent.json"
cmp "$work/prompt-stream-cross.json" "$work/prompt-stream-absent.json"
test "$(post_ticket "$work/auth.header" acme t-over-budget "$prompt_url")" = 503
problem 503 provider-budget-exhausted
test "$(request -H "@$work/auth.header" -H 'X-Tenant-ID: acme' -H 'Content-Type: text/plain' -d '{"ticket_id":"t-17"}' "$prompt_url")" = 415
problem 415 unsupported-media-type
test "$(request -X GET -H "@$work/auth.header" "$prompt_url")" = 405
problem 405 method-not-allowed
test "$(request -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}' "$prompt_url")" = 401
problem 401 invalid-credentials
# No inference or debit may occur before any of the admission checks above.
if tail -c +"$offset" "$work/app.log" | grep -Eq '^PROMPT_SSE attempts=[1-9]'; then exit 1; fi
test "$(request -H "@$work/auth.header" "$edge/tenants/acme/usage/self?route=classify")" = 200
jq -e '.limit == 8 and .used == 0 and .remaining == 8' "$work/body" >/dev/null
stage=prompt_stream_proxy_incremental
log_offset
consume_prompt t-17 final 0
wait_marker "$offset" 'PROMPT_SSE attempts=1'
wait_marker "$offset" 'PROMPT_SSE joined=1'
wait_marker "$offset" 'PROMPT_SSE active=0'
stage=prompt_stream_direct_incremental
log_offset
consume_prompt t-17 final 1
wait_marker "$offset" 'PROMPT_SSE attempts=2'
wait_marker "$offset" 'PROMPT_SSE joined=2'
wait_marker "$offset" 'PROMPT_SSE active=0'
stage=prompt_stream_invalid
log_offset
consume_prompt t-malformed invalid 0
wait_marker "$offset" 'PROMPT_SSE attempts=3'
wait_marker "$offset" 'PROMPT_SSE joined=3'
wait_marker "$offset" 'PROMPT_SSE active=0'
log_offset
consume_prompt t-schema invalid 0
wait_marker "$offset" 'PROMPT_SSE attempts=4'
wait_marker "$offset" 'PROMPT_SSE joined=4'
wait_marker "$offset" 'PROMPT_SSE active=0'
stage=prompt_stream_deadline
log_offset
consume_prompt t-timeout deadline 0
wait_marker "$offset" 'PROMPT_SSE attempts=5'
wait_marker "$offset" 'PROMPT_SSE joined=5'
wait_marker "$offset" 'PROMPT_SSE active=0'
stage=prompt_stream_disconnect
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
wait_marker "$offset" 'PROMPT_SSE joined=6'
wait_marker "$offset" 'PROMPT_SSE active=0'
stage=prompt_stream_shared_quota
# The JSON endpoint and streams must debit the same classify bucket.
test "$(post_ticket "$work/auth.header" acme t-17 "$json_url")" = 200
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
test "$(request -H "@$work/auth.header" "$edge/tenants/acme/usage/self?route=classify")" = 200
jq -e '.limit == 8 and .used == 8 and .remaining == 0' "$work/body" >/dev/null
# The JSON debit and seven stream debits exhaust the shared bucket.
log_offset
test "$(post_ticket "$work/auth.header" acme t-17 "$prompt_url")" = 429
problem 429 quota-exhausted
awk 'tolower($0) ~ /^retry-after:/ { count++; value=substr($0,index($0,":")+1); sub(/^[ \t]*/, "", value); sub(/[ \t]*$/, "", value); if (value ~ /^[0-9]+$/ && value+0 > 0) ok=1 } END { exit !(count == 1 && ok) }' "$work/normalized-headers"
if tail -c +"$offset" "$work/app.log" | grep -Eq '^PROMPT_SSE attempts=([89]|[1-9][0-9]+)'; then exit 1; fi
stage=prompt_stream_witness_tenant
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/other/usage/self?route=classify")" = 200
jq -e '.used == 0' "$work/body" >/dev/null
log_offset
consume_prompt t-17 final 0 other
wait_marker "$offset" 'PROMPT_SSE attempts=8'
wait_marker "$offset" 'PROMPT_SSE joined=8'
wait_marker "$offset" 'PROMPT_SSE active=0'
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/other/usage/self?route=classify")" = 200
jq -e '.used == 1' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" "$edge/tenants/acme/usage/self?route=classify")" = 200
jq -e '.limit == 8 and .used == 8 and .remaining == 0' "$work/body" >/dev/null
kill -TERM "$app_pid"
wait "$app_pid"; app_pid=
awk '/^PROMPT_SSE attempts=/ { value=$0; sub(/^.*=/, "", value); if (value+0 > 8) bad=1; last=value } END { exit !(last == 8 && !bad) }' "$work/app.log"
awk '/^PROMPT_SSE joined=/ { value=$0; sub(/^.*=/, "", value); if (value+0 > 8) bad=1; last=value } END { exit !(last == 8 && !bad) }' "$work/app.log"
printf '%s\n' 'fixture-internal-note' 'fixture-never-egress-secret' 'fixture-upstream-error-canary' "$token" "$witness" "$client_secret" "$witness_secret" > "$work/prompt-redactions"
if grep -F -f "$work/prompt-redactions" "$work/prompt.capture" "$work/slow.body" "$work/app.log" "$work/nginx.log" >/dev/null; then
    echo 'Prompt stream output leaked a protected fixture value' >&2; exit 1
fi
test ! -e "${socket%/*}"; socket=
echo 'PASS protected prompt stream admission, incremental delivery, invalid output, cancellation and shared quota'
