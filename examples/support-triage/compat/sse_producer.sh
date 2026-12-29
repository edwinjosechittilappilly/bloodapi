#!/bin/sh
# Research-only pinned public SSE head and bounded producer proof.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-sse-producer.XXXXXXXX")
server= proxy= client=
cleanup() {
    trap - EXIT HUP INT TERM
    for pid in "$client" "$proxy" "$server"; do
        if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    done
    rm -rf "$d"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
version=$("$BLOOD" --version)
case "$version" in 'blood 0.0.25 '*) ;; *) echo 'expected Blood 0.0.25' >&2; exit 1 ;; esac
printf '%s; %s %s; %s\n' "$version" "$(uname -s)" "$(uname -m)" "$(nginx -v 2>&1)"
case $# in
    0)
        observer="$d/observer"
        "$BLOOD" --frozen build triage_stream_native.main -o "$observer"
        ;;
    1) observer=$1 ;;
    *) echo "Usage: sh $0 [compiled-stream-observer]" >&2; exit 2 ;;
esac
"$BLOOD" --frozen build triage_sse_producer.main -o "$d/listener"
start_server() {
    : >"$d/server.err"
    "$d/listener" >"$d/server.out" 2>"$d/server.err" & server=$!
    n=0
    while ! grep -q '^PORT [0-9][0-9]*$' "$d/server.err"; do
        kill -0 "$server" 2>/dev/null || { cat "$d/server.err" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'listener timed out' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    upstream=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$d/server.err" | head -n 1)
}
start_proxy() {
    port=$("$observer" free-port 2>&1)
    cat >"$d/nginx.conf" <<EOF
pid $d/nginx.pid;
error_log $d/error.log notice;
events { worker_connections 64; }
http { access_log off;
client_body_temp_path $d/client_body;
proxy_temp_path $d/proxy;
fastcgi_temp_path $d/fastcgi;
uwsgi_temp_path $d/uwsgi;
scgi_temp_path $d/scgi;
server { listen 127.0.0.1:$port;
location / { proxy_pass http://127.0.0.1:$upstream; proxy_http_version 1.1;
proxy_buffering off; proxy_read_timeout 60s; send_timeout 60s; } } }
EOF
    nginx -p "$d/" -c "$d/nginx.conf" -g 'daemon off;' >"$d/nginx.out" 2>&1 & proxy=$!
    n=0
    while :; do
        kill -0 "$proxy" 2>/dev/null || { cat "$d/nginx.out" "$d/error.log" >&2; exit 1; }
        if [ -f "$d/nginx.pid" ] && [ "$(cat "$d/nginx.pid")" = "$proxy" ] &&
            lsof -nP -a -p "$proxy" -iTCP@127.0.0.1:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then break; fi
        [ "$n" -lt 100 ] || { echo 'nginx timed out' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
}
start_stream() {
    : >"$d/headers"; : >"$d/body"
    curl -sS -N --max-time 8 -D "$d/headers" "http://127.0.0.1:$port/events" >"$d/body" 2>"$d/curl.err" & client=$!
    n=0
    while ! grep -q '^data: working$' "$d/body"; do
        kill -0 "$client" 2>/dev/null || { cat "$d/headers" "$d/body" "$d/curl.err" "$d/server.err" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'progress did not flush' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    grep -Eq '^HTTP/[0-9.]+ 200 ' "$d/headers"
    tr -d '\r' <"$d/headers" | grep -iq '^content-type: *text/event-stream$'
    awk 'BEGIN { n=0 } { sub(/\r$/, ""); if (tolower($0) ~ /^cache-control:/) { n++; value=tolower($0); sub(/^cache-control:[[:space:]]*/, "", value) } } END { exit !(n == 1 && value == "no-store") }' "$d/headers"
    [ "$(curl -sS --max-time 2 -o "$d/occupied" -w '%{http_code}' "http://127.0.0.1:$port/status")" = 409 ]
    [ "$(cat "$d/occupied")" = occupied ]
}
check_slot() {
    n=0
    while :; do
        status=$(curl -sS --max-time 2 -o "$d/status" -w '%{http_code}' "http://127.0.0.1:$port/status")
        [ "$status" = 200 ] && [ "$(cat "$d/status")" = available ] && break
        [ "$status" = 409 ] || { echo "unexpected status $status" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'slot not released' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    tail -n 1 "$d/server.err" | grep -qx 'SLOT available'
}
for mode in direct nginx; do
    start_server
    if [ "$mode" = nginx ]; then start_proxy; else port=$upstream; fi
    for action in complete error; do
        start_stream
        curl -fsS --max-time 2 "http://127.0.0.1:$port/$action" >"$d/control"
        [ "$(cat "$d/control")" = accepted ]
        wait "$client" || { client=; echo 'terminal stream failed' >&2; exit 1; }; client=
        if [ "$action" = complete ]; then event=completed; data=validated; else event=error; data=producer_failed; fi
        printf 'event: progress\nid: 1\ndata: working\n\nevent: %s\nid: 2\ndata: %s\n\n' "$event" "$data" >"$d/expected"
        cmp "$d/expected" "$d/body"
        check_slot
        echo "PASS $mode $action: no-store, progress, explicit terminal and EOF"
    done
    start_stream
    kill "$client" 2>/dev/null || :; wait "$client" 2>/dev/null || :; client=
    check_slot
    tail -n 2 "$d/server.err" >"$d/log-tail"
    printf 'PRODUCER cancel joined\nSLOT available\n' >"$d/log-expected"
    cmp "$d/log-expected" "$d/log-tail"
    echo "PASS $mode disconnect: producer acknowledged stop and joined before slot became available"
    start_stream
    curl -fsS --max-time 2 "http://127.0.0.1:$port/drain" >"$d/control"
    [ "$(cat "$d/control")" = draining ]
    wait "$client" || { client=; echo 'drain stream failed' >&2; exit 1; }; client=
    printf 'event: progress\nid: 1\ndata: working\n\n' >"$d/expected"
    cmp "$d/expected" "$d/body"
    wait "$server" || { server=; echo 'listener failed' >&2; exit 1; }; server=
    tail -n 2 "$d/server.err" >"$d/log-tail"
    cmp "$d/log-expected" "$d/log-tail"
    echo "PASS $mode drain: producer joined; EOF without terminal is incomplete"
    if [ -n "$proxy" ]; then kill "$proxy"; wait "$proxy" 2>/dev/null || :; proxy=; fi
done
