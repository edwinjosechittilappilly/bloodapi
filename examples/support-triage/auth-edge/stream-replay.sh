# Sourced by protected-replay.sh. All credentials and response bodies remain private.
request() {
    curl --noproxy '*' -sS --max-time 5 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@"
}
wait_bounded() {
    timeout "${2:-10}" tail --pid="$1" -f /dev/null || return 1
    wait "$1"
}
capture_fault() {
    if curl --noproxy '*' -sS -N --max-time 15 -D "$work/fault.headers" -H "@$work/auth.header" "$stream_url" > "$work/fault.body"; then
        fault_status=0
    else
        fault_status=$?
    fi
    case "$fault_status" in 0|18|52|56) : ;; *) return 1 ;; esac
}
complete_fault_frames() {
    tr -d '\r' < "$work/fault.headers" > "$work/fault.normalized-headers" || return 1
    grep -Eiq '^HTTP/[0-9.]+ 200([[:space:]]|$)' "$work/fault.normalized-headers" || return 1
    grep -Eiq '^content-type: text/event-stream$' "$work/fault.normalized-headers" || return 1
    test "$(grep -Eic '^content-type:' "$work/fault.normalized-headers")" = 1 || return 1
    if [ "$1" = error ]; then
        test "$(tail -c 2 "$work/fault.body" | od -An -tx1 | tr -d ' \n')" = 0a0a || return 1
    fi
    awk -v kind="$1" -v output="$work/fault-error.json" -v progress_output="$work/fault-progress.jsonl" '
        { sub(/\r$/, "") }
        terminal { bad = 1; next }
        /^event: / {
            if (event != "" || data != "" || comment) bad = 1
            event = substr($0, 8)
            if (event != "progress" && event != "error") bad = 1
            next
        }
        /^data: / {
            if (event == "" || data != "" || comment) bad = 1
            data = substr($0, 7)
            next
        }
        /^:/ {
            if (event != "" || data != "") bad = 1
            comment = 1
            next
        }
        /^$/ {
            if (comment && event == "" && data == "") { comment = 0; next }
            if (event == "progress" && data != "") { progress++; print data > progress_output }
            else if (event == "error" && data != "" && progress > 0) {
                errors++; terminal = 1; print data > output
            } else bad = 1
            event = ""; data = ""; comment = 0
            next
        }
        { bad = 1 }
        END {
            if (kind == "error" && (errors != 1 || !terminal || event != "" || data != "" || comment)) bad = 1
            exit !(progress > 0 && !bad)
        }
    ' "$work/fault.body" || return 1
    jq -se 'length > 0 and all(.[]; (.completed | type == "number" and floor == . and . > 0) and (.total | type == "number" and floor == . and . > 0) and .completed <= .total) and (reduce .[] as $p ({previous: 0, total: .[0].total, valid: true}; .valid = (.valid and $p.completed > .previous and $p.total == .total) | .previous = $p.completed) | .valid)' "$work/fault-progress.jsonl" >/dev/null || return 1
    if [ "$1" = error ]; then
        jq -se 'length == 1 and .[0].code == "export_failed"' "$work/fault-error.json" >/dev/null || return 1
    fi
}
fault_parser_selftest() {
    printf 'HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n\r\n' > "$work/fault.headers"
    printf 'event: progress\ndata: {"completed":1,"total":2}\n\nevent: error\ndata: {"code":"export_failed"}\n\n' > "$work/fault.body"
    complete_fault_frames error || return 1
    cp "$work/fault.body" "$work/fault.valid"
    printf 'event: progress\ndata: {"completed":2,"total":2}\n\n' >> "$work/fault.body"
    if complete_fault_frames error; then return 1; fi
    cp "$work/fault.valid" "$work/fault.body"
    printf 'event: error\ndata: {"code":"export_failed"}\n\n' >> "$work/fault.body"
    if complete_fault_frames error; then return 1; fi
    cp "$work/fault.valid" "$work/fault.body"
    printf 'data: unexpected\n\n' >> "$work/fault.body"
    if complete_fault_frames error; then return 1; fi
    printf 'event: progress\ndata: {"completed":1,"total":2}\n\nevent: error\ndata: {"code":"export_failed"}\n' > "$work/fault.body"
    if complete_fault_frames error; then return 1; fi
    printf 'event: error\ndata: {"code":"export_failed"}\n\nevent: progress\ndata: {"completed":1,"total":2}\n\n' > "$work/fault.body"
    if complete_fault_frames error; then return 1; fi
    printf 'event: progress\ndata: {"completed":3,"total":2}\n\nevent: error\ndata: {"code":"export_failed"}\n\n' > "$work/fault.body"
    if complete_fault_frames error; then return 1; fi
    cp "$work/fault.valid" "$work/fault.body"
    printf 'HTTP/1.1 503 Service Unavailable\r\nContent-Type: text/event-stream\r\n\r\n' > "$work/fault.headers"
    if complete_fault_frames error; then return 1; fi
    printf 'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n' > "$work/fault.headers"
    if complete_fault_frames error; then return 1; fi
    sleep 5 & wait_pid=$!
    if wait_bounded "$wait_pid" 0.1; then
        wait_pid=
        return 1
    fi
    kill "$wait_pid" 2>/dev/null || :
    wait "$wait_pid" 2>/dev/null || :
    wait_pid=
}
stream_problem() {
    request_id=$(jq -er --argjson status "$1" 'select(.status == $status) | .requestId | select(type == "string" and length > 0)' "$work/body")
    awk -v expected="$request_id" '
        { sub(/\r$/, "") }
        tolower($0) ~ /^x-request-id:/ {
            value = $0
            sub(/^[^:]*:[[:space:]]*/, "", value)
            count++
            if (value != expected) bad = 1
        }
        END { exit !(count == 1 && !bad) }
    ' "$work/headers"
}
stream_url=$edge/tenants/acme/exports/42/events
stage=stream_observer_controls
fault_parser_selftest
stage=stream_readiness
test "$(request "$edge/health/ready")" = 200
stage=stream_auth_and_canonical_target
test "$(request "$stream_url")" = 401
stream_problem 401
test "$(request -H 'Authorization: Bearer invalid-synthetic-token' "$stream_url")" = 401
stream_problem 401
test "$(curl --noproxy '*' -sS --max-time 5 -I -o /dev/null -w '%{http_code}' -H "@$work/auth.header" "$stream_url")" = 405
test "$(request -X POST -H "@$work/auth.header" "$stream_url")" = 405
stream_problem 405
grep -Eiq '^Allow: GET' "$work/headers"
for target in '/tenants//acme/exports/42/events' '/tenants/acme/exports/%34%32/events' '/tenants/acme/exports/42/events?unexpected=1'; do
    test "$(request --path-as-is -H "@$work/auth.header" "$edge$target")" = 404
    stream_problem 404
done
test "$(request -H "@$work/auth.header" "$edge/tenants/other/exports/42/events")" = 404
stream_problem 404
cp "$work/body" "$work/cross-stream.json"
test "$(request -H "@$work/auth.header" "$edge/tenants/acme/exports/99/events")" = 404
stream_problem 404
jq -S 'del(.requestId)' "$work/cross-stream.json" > "$work/cross-normalized.json"
jq -S 'del(.requestId)' "$work/body" > "$work/absent-normalized.json"
cmp "$work/cross-normalized.json" "$work/absent-normalized.json"

# A FIFO gives the consumer each complete SSE frame as it arrives; curl's
# --no-buffer disables its own output buffering. The producer gate is released
# only after a complete validated progress frame and a subsequent heartbeat.
consume_stream() {
    expected_bytes=$1
    gate=$2
    expected_id=$3
    shift 3
    rm -f "$work/stream.fifo" "$work/stream.headers"
    mkfifo "$work/stream.fifo"
    curl --noproxy '*' -sS -N --max-time 15 -D "$work/stream.headers" "$@" > "$work/stream.fifo" &
    stream_curl_pid=$!
    event= data= progress=0 complete=0 heartbeat=0
    while IFS= read -r line; do
        line=$(printf '%s' "$line" | tr -d '\r')
        case "$line" in
            'event: '*) event=${line#event: } ;;
            'data: '*) data=${line#data: } ;;
            '')
                case "$event" in
                    progress)
                        test "$complete" = 0
                        printf '%s\n' "$data" | jq -e '(.completed | type == "number" and floor == . and . > 0) and (.total | type == "number" and floor == . and . > 0) and .completed <= .total' >/dev/null
                        progress=$((progress + 1))
                        ;;
                    complete)
                        test "$progress" -gt 0
                        test "$complete" = 0
                        test "$gate" = 0
                        printf '%s\n' "$data" | jq -e --argjson bytes "$expected_bytes" '.exported == 1 and .title_bytes == $bytes' >/dev/null
                        complete=1 ;;
                    error) echo 'Unexpected terminal stream error' >&2; return 1 ;;
                    '')
                        if [ "$gate" = 1 ] && [ "$heartbeat" = 1 ] && [ "$progress" -gt 0 ]; then
                            test ! -e "$BLOODAPI_SSE_CONTROL_DIR/release"
                            : > "$BLOODAPI_SSE_CONTROL_DIR/release"
                            gate=0
                        fi ;;
                    *) echo 'Unexpected stream event' >&2; return 1 ;;
                esac
                event= data= heartbeat=0 ;;
            ':'*) heartbeat=1 ;;
            *) echo 'Malformed stream frame' >&2; return 1 ;;
        esac
    done < "$work/stream.fifo"
    wait "$stream_curl_pid"
    stream_curl_pid=
    test "$gate" = 0
    test "$progress" -gt 0
    test "$complete" = 1
    tr -d '\r' < "$work/stream.headers" > "$work/stream.normalized-headers"
    grep -Eiq '^HTTP/[0-9.]+ 200([[:space:]]|$)' "$work/stream.normalized-headers"
    grep -Eiq '^content-type: text/event-stream$' "$work/stream.normalized-headers"
    grep -Eiq '^cache-control: no-store$' "$work/stream.normalized-headers"
    test "$(grep -Eic '^cache-control:' "$work/stream.normalized-headers")" = 1
    awk -v expected="$expected_id" '
        tolower($0) ~ /^x-request-id:/ {
            value = $0
            sub(/^[^:]*:[[:space:]]*/, "", value)
            count++
            if (value == "" || (expected != "" && value != expected)) bad = 1
        }
        END { exit !(count == 1 && !bad) }
    ' "$work/stream.normalized-headers"
}

stage=stream_proxy_progress
consume_stream 17 1 '' -H "@$work/auth.header" "$stream_url"
stage=stream_direct_no_store
log_offset=$(($(wc -c < "$work/app.log") + 1))
consume_stream 17 0 0123456789abcdef0123456789abcdef --unix-socket "$socket" -H 'X-BloodAPI-Subject: agent-demo' -H 'X-Request-Id: 0123456789abcdef0123456789abcdef' 'http://localhost/tenants/acme/exports/42/events'
timeout 5 sh -c 'tail -c +"$1" -f "$2" | grep -qm1 "^STREAM active=0$"' sh "$log_offset" "$work/app.log"
stage=stream_disconnect
rm -f "$BLOODAPI_SSE_CONTROL_DIR/release" "$work/stream.fifo"
log_offset=$(($(wc -c < "$work/app.log") + 1))
mkfifo "$work/stream.fifo"
curl --noproxy '*' -sS -N --max-time 15 -H "@$work/witness-auth.header" \
    "$edge/tenants/other/exports/42/events" > "$work/stream.fifo" &
stream_curl_pid=$!
exec 3< "$work/stream.fifo"
event=
while IFS= read -r line <&3; do
    line=$(printf '%s' "$line" | tr -d '\r')
    case "$line" in
        'event: '*) event=${line#event: } ;;
        '') [ "$event" != progress ] || break; event= ;;
    esac
done
test "$event" = progress
timeout 5 sh -c 'tail -c +"$1" -f "$2" | grep -qm1 "^STREAM active=1$"' sh "$log_offset" "$work/app.log"
kill -KILL "$stream_curl_pid"
wait "$stream_curl_pid" 2>/dev/null || :
stream_curl_pid=
exec 3<&-
timeout 5 sh -c 'tail -c +"$1" -f "$2" | grep -qm1 "^STREAM active=0$"' sh "$log_offset" "$work/app.log"
: > "$BLOODAPI_SSE_CONTROL_DIR/release"
stage=stream_scoped_title
"$work/stream-consumer" "$proxy_port" "$work/witness-auth.header"
stage=stream_quota
test "$(request -H "@$work/auth.header" "$stream_url")" = 429
stream_problem 429
grep -iq '^Retry-After:' "$work/headers"
kill -TERM "$app_pid"
wait_bounded "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
grep -q '^STREAM final_starts=4$' "$work/app.log"

# Each fault mode gets a fresh private listener and its own quota state.
restart_stream_fixture() {
    if [ -n "$proxy_pid" ]; then
        kill -TERM "$proxy_pid"
        wait_bounded "$proxy_pid" || return 1
        proxy_pid=
    fi
    if [ -n "$app_pid" ]; then
        kill -TERM "$app_pid"
        wait_bounded "$app_pid"
        app_pid=
        test ! -e "${socket%/*}"
        socket=
    fi
    rm -f "$BLOODAPI_SSE_CONTROL_DIR/release" "$work/app.log"
    BLOODAPI_SSE_FIXTURE_MODE=$1
    export BLOODAPI_SSE_FIXTURE_MODE
    TMPDIR="$work/public" "$work/protected-listener" 'http://hydra:4444/' >"$work/app.log" 2>&1 & app_pid=$!
    n=0
    until grep -q '^UNIX /tmp/bloodapi-[0-9a-f]*/app.sock$' "$work/app.log"; do
        if ! kill -0 "$app_pid" 2>/dev/null || [ "$n" -ge 120 ]; then exit 1; fi
        n=$((n + 1)); sleep .05
    done
    socket=$(sed -n 's/^UNIX //p' "$work/app.log")
    sh "$here/protected-gateway-nginx.sh" "$socket" "$proxy_port" "$decision_url" > "$work/nginx.conf"
    if [ "${2:-}" = timeout ]; then
        awk '{ print; if ($0 ~ /location @verified_stream \{/) print "            proxy_read_timeout 100ms;" }' "$work/nginx.conf" > "$work/nginx-timeout.conf"
        mv "$work/nginx-timeout.conf" "$work/nginx.conf"
    fi
    "$nginx" -p "$work/" -c "$work/nginx.conf" -g 'daemon off;' >"$work/nginx.log" 2>&1 & proxy_pid=$!
    n=0
    until lsof -nP -a -p "$proxy_pid" -iTCP@127.0.0.1:"$proxy_port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; do
        if ! kill -0 "$proxy_pid" 2>/dev/null || [ "$n" -ge 120 ]; then exit 1; fi
        n=$((n + 1)); sleep .05
    done
}
stage=stream_terminal_error
restart_stream_fixture error
capture_fault
complete_fault_frames error
stage=stream_overflow
restart_stream_fixture overflow
capture_fault
complete_fault_frames incomplete
stage=stream_upstream_timeout
restart_stream_fixture hold timeout
capture_fault
complete_fault_frames incomplete
grep -q 'upstream timed out' "$work/error.log"
timeout 5 sh -c 'tail -f "$1" | grep -qm1 "^STREAM active=0$"' sh "$work/app.log"
stage=stream_proxy_truncation
restart_stream_fixture hold
rm -f "$work/stream.fifo"
mkfifo "$work/stream.fifo"
curl --noproxy '*' -sS -N --max-time 15 -H "@$work/auth.header" "$stream_url" > "$work/stream.fifo" &
stream_curl_pid=$!
exec 3< "$work/stream.fifo"
event=
while IFS= read -r line <&3; do
    line=$(printf '%s' "$line" | tr -d '\r')
    case "$line" in
        'event: '*) event=${line#event: } ;;
        '') [ "$event" != progress ] || break; event= ;;
    esac
done
test "$event" = progress
kill -STOP "$proxy_pid"
pkill -KILL -P "$proxy_pid"
kill -KILL "$proxy_pid"
wait "$proxy_pid" 2>/dev/null || :
proxy_pid=
timeout 15 cat <&3 > "$work/truncated.body"
exec 3<&-
if wait "$stream_curl_pid" 2>/dev/null; then client_status=0; else client_status=$?; fi
stream_curl_pid=
test "$client_status" -ne 28
if grep -q '^event: complete' "$work/truncated.body"; then exit 1; fi
timeout 5 sh -c 'tail -f "$1" | grep -qm1 "^STREAM active=0$"' sh "$work/app.log"
stage=stream_stalled_reader
restart_stream_fixture stress
rm -f "$work/slow-release"
"$work/slow-reader" "$proxy_port" "$work/auth.header" "$work/slow-release" > "$work/slow.out" 2> "$work/slow.err" &
stream_curl_pid=$!
timeout 10 sh -c 'tail -f "$1" | grep -qm1 "^PROGRESS$"' sh "$work/slow.out"
timeout 5 sh -c 'tail -f "$1" | grep -qm1 "^STREAM active=1$"' sh "$work/app.log"
timeout 20 sh -c 'tail -f "$1" | grep -qm1 "^STREAM write_timeouts=1$"' sh "$work/app.log"
timeout 5 sh -c 'tail -f "$1" | grep -qm1 "^STREAM active=0$"' sh "$work/app.log"
: > "$work/slow-release"
wait "$stream_curl_pid"
stream_curl_pid=
grep -q '^EOF_INCOMPLETE$' "$work/slow.err"
stage=stream_active_drain
restart_stream_fixture hold
rm -f "$work/stream.fifo"
mkfifo "$work/stream.fifo"
curl --noproxy '*' -sS -N --max-time 15 -H "@$work/auth.header" "$stream_url" > "$work/stream.fifo" &
stream_curl_pid=$!
exec 3< "$work/stream.fifo"
event=
while IFS= read -r line <&3; do
    line=$(printf '%s' "$line" | tr -d '\r')
    case "$line" in
        'event: '*) event=${line#event: } ;;
        '') [ "$event" != progress ] || break; event= ;;
    esac
done
test "$event" = progress
kill -TERM "$app_pid"
timeout 15 cat <&3 > "$work/drain.body"
exec 3<&-
if wait "$stream_curl_pid" 2>/dev/null; then client_status=0; else client_status=$?; fi
stream_curl_pid=
test "$client_status" -ne 28
wait_bounded "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
if grep -q '^event: complete' "$work/drain.body"; then exit 1; fi
stage=stream_upstream_refusal
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/other/exports/42/events")" = 503
stream_problem 503
stage=stream_revoked_credential
restart_stream_fixture normal
printf '%s' "$token" > "$work/revocation.token"
curl --noproxy '*' -fsS --max-time 5 -X POST "$issuer_admin/admin/oauth2/introspect" \
    --data-urlencode "token@$work/revocation.token" > "$work/introspection.json"
jq -e '.active == true' "$work/introspection.json" >/dev/null
curl --noproxy '*' -fsS --max-time 5 -u "agent-demo:$client_secret" -X POST "$issuer_api/oauth2/revoke" \
    --data-urlencode "token@$work/revocation.token" --data-urlencode 'token_type_hint=access_token' > /dev/null
curl --noproxy '*' -fsS --max-time 5 -X POST "$issuer_admin/admin/oauth2/introspect" \
    --data-urlencode "token@$work/revocation.token" > "$work/introspection.json"
jq -e '.active == false' "$work/introspection.json" >/dev/null
test "$(request -H "@$work/auth.header" "$stream_url")" = 401
stream_problem 401
kill -TERM "$app_pid"
wait_bounded "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
grep -q '^STREAM final_starts=0$' "$work/app.log"
stage=stream_admission_refusal
restart_stream_fixture refuse
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/other/exports/42/events")" = 503
stream_problem 503
kill -TERM "$app_pid"
wait_bounded "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
grep -q '^STREAM final_starts=0$' "$work/app.log"
stage=stream_verifier_outage
restart_stream_fixture normal
issuer_suspend_verifier
test "$(request "$edge/health/ready")" = 503
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/other/exports/42/events")" = 503
stream_problem 503
echo 'PASS protected stream authorization, revocation, admission refusal, gated progress, scoped result, no-store, quota and lifecycle boundaries'
