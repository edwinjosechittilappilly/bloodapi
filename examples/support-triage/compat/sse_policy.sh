#!/bin/sh
# Disposable real-socket probe; the proxy override is a deployment policy, not a Blood default.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-sse-policy.XXXXXXXX")
server= proxy= client=
stop_child() {
    kill "$1" 2>/dev/null || :
    tries=0
    while kill -0 "$1" 2>/dev/null && [ "$tries" -lt 40 ]; do
        tries=$((tries + 1)); sleep .05
    done
    if kill -0 "$1" 2>/dev/null; then kill -KILL "$1" 2>/dev/null || :; fi
    wait "$1" 2>/dev/null || :
}
wait_child() {
    tries=0
    while kill -0 "$1" 2>/dev/null && [ "$tries" -lt 100 ]; do
        tries=$((tries + 1)); sleep .05
    done
    if kill -0 "$1" 2>/dev/null; then stop_child "$1"; return 1; fi
    wait "$1"
}
event_complete() {
    awk -v event="$2" -v id="$3" -v data="$4" 'BEGIN { state=0; found=0 }
        state==0 && $0=="event: " event { state=1; next }
        state==1 && $0=="id: " id { state=2; next }
        state==2 && $0=="data: " data { state=3; next }
        state==3 && $0=="" { found=1; exit }
        { state=0 }
        END { exit !found }' "$1"
}
cleanup() {
    trap - EXIT HUP INT TERM
    for pid in "$client" "$proxy" "$server"; do
        if [ -n "$pid" ]; then stop_child "$pid"; fi
    done
    rm -rf "$d"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
printf 'event: progress\nid: 1\ndata: working\n' >"$d/partial"
if event_complete "$d/partial" progress 1 working; then echo 'partial frame accepted' >&2; exit 1; fi
sleep .1
printf '\n' >>"$d/partial"
event_complete "$d/partial" progress 1 working || { echo 'complete frame rejected' >&2; exit 1; }
echo 'PASS partial-frame: delimiter required after delayed data line'
version=$("$BLOOD" --version)
printf '%s\n' "$version"
expected=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
pin=$(sh ../../../tools/blood-candidate.sh tag)
[ "$expected" = "${pin#v}" ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case "$version" in "blood $expected "*) ;; *) echo "expected Blood $expected" >&2; exit 1 ;; esac
"$BLOOD" --frozen build triage_sse_policy.main -o "$d/listener"
# Reuse the existing native observer solely for allocating an ephemeral port.
"$BLOOD" --frozen build triage_stream_native.main -o "$d/observer"
printf 'target=%s %s; %s\n' "$(uname -s)" "$(uname -m)" "$(nginx -v 2>&1)"
"$d/listener" >"$d/server.out" 2>"$d/server.err" & server=$!
n=0
while ! grep -q '^PORT [0-9][0-9]*$' "$d/server.err"; do
    kill -0 "$server" 2>/dev/null || { cat "$d/server.err" >&2; exit 1; }
    [ "$n" -lt 100 ] || { echo 'listener startup timed out' >&2; exit 1; }
    n=$((n + 1)); sleep .05
done
upstream=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$d/server.err" | head -n 1)
port=$("$d/observer" free-port 2>&1)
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
proxy_buffering off; proxy_read_timeout 60s; send_timeout 60s;
proxy_hide_header Cache-Control; add_header Cache-Control no-store always;
} } }
EOF
nginx -p "$d/" -c "$d/nginx.conf" -g 'daemon off;' >"$d/nginx.out" 2>&1 & proxy=$!
n=0
while :; do
    kill -0 "$proxy" 2>/dev/null || { cat "$d/nginx.out" "$d/error.log" >&2; exit 1; }
    if [ -f "$d/nginx.pid" ] && [ "$(cat "$d/nginx.pid")" = "$proxy" ] &&
       lsof -nP -a -p "$proxy" -iTCP@127.0.0.1:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then break; fi
    [ "$n" -lt 100 ] || { echo 'nginx listener startup timed out' >&2; exit 1; }
    n=$((n + 1)); sleep .05
done
start() {
    : >"$d/headers"; : >"$d/body"
    curl -q --noproxy '*' -sS -N --max-time 8 -D "$d/headers" "http://127.0.0.1:$1/$2" >"$d/body" 2>"$d/curl.err" & client=$!
    n=0
    while ! event_complete "$d/body" progress 1 working; do
        kill -0 "$client" 2>/dev/null || { cat "$d/headers" "$d/body" "$d/curl.err" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo "stream $2 did not flush" >&2; exit 1; }
        n=$((n + 1)); sleep .05
    done
    grep -Eq '^HTTP/[0-9.]+ 200 ' "$d/headers" || { echo 'stream did not return HTTP 200' >&2; exit 1; }
    tr -d '\r' <"$d/headers" | grep -iq '^content-type: *text/event-stream$' || { echo 'unexpected stream content type' >&2; exit 1; }
}
stop_client() { stop_child "$client"; client=; }
cache_is() {
    awk -v expected="$1" 'BEGIN { IGNORECASE=1; n=0 } { sub(/\r$/, ""); if (tolower($0) ~ /^cache-control:/) { n++; value=tolower($0); sub(/^cache-control:[[:space:]]*/, "", value) } } END { exit !(n == 1 && value == expected) }' "$d/headers"
}
release_slot() {
    n=0
    while :; do
        status=$(curl -q --noproxy '*' -sS --max-time 2 -o "$d/reacquire" -w '%{http_code}' "http://127.0.0.1:$port/status")
        if [ "$status" = 200 ] && grep -qx 'available' "$d/reacquire"; then break; fi
        [ "$status" = 409 ] || { echo "unexpected slot status: $status" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'slot not released after disconnect' >&2; exit 1; }
        n=$((n + 1)); sleep .05
    done
}
start "$upstream" hold
cache_is no-cache || { echo 'direct cache policy was not exactly no-cache' >&2; exit 1; }
echo 'PASS direct-cache: exactly no-cache (not no-store)'
stop_client
release_slot
for kind in completed errored; do
    start "$port" "$kind"
    cache_is no-store || { echo 'gateway cache policy was not exactly no-store' >&2; exit 1; }
    if [ "$kind" = completed ]; then event=completed; data=validated; else event=error; data=producer_failed; fi
    n=0
    while ! event_complete "$d/body" "$event" 2 "$data"; do
        kill -0 "$client" 2>/dev/null || { echo 'terminal stream closed prematurely' >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo "missing $event terminal" >&2; exit 1; }
        n=$((n + 1)); sleep .05
    done
    printf 'event: progress\nid: 1\ndata: working\n\nevent: %s\nid: 2\ndata: %s\n\n' "$event" "$data" >"$d/expected"
    cmp -s "$d/expected" "$d/body" || { echo "unexpected $kind event sequence" >&2; exit 1; }
    echo "PASS gateway-$kind: progress and explicit $event event; exactly no-store"
    stop_client
    release_slot
done
start "$port" hold
cache_is no-store || { echo 'gateway hold cache mismatch' >&2; exit 1; }
status=$(curl -q --noproxy '*' -sS --max-time 2 -o "$d/occupied" -w '%{http_code}' "http://127.0.0.1:$port/hold")
[ "$status" = 409 ] && grep -q '^occupied$' "$d/occupied" || { echo 'held slot did not return 409' >&2; exit 1; }
stop_client
release_slot
start "$port" hold
cache_is no-store || { echo 'reacquired stream cache mismatch' >&2; exit 1; }
echo 'PASS disconnect: occupied slot returned 409 and was reacquired after client disconnect'
curl -q --noproxy '*' -fsS --max-time 2 "http://127.0.0.1:$port/drain" >"$d/drain"
[ "$(cat "$d/drain")" = draining ] || { echo 'drain control failed' >&2; exit 1; }
if ! wait_child "$client"; then client=; echo 'drain stream did not reach clean EOF within deadline' >&2; exit 1; fi
client=
printf 'event: progress\nid: 1\ndata: working\n\n' >"$d/expected"
cmp -s "$d/expected" "$d/body" || { echo 'unexpected event during drain' >&2; exit 1; }
wait_child "$server" || { server=; echo 'listener failed or timed out' >&2; exit 1; }; server=
grep -q '^DRAIN_CALLBACK shutdown$' "$d/server.err" || { echo 'missing shutdown callback' >&2; exit 1; }
echo 'PASS drain: EOF without terminal event; shutdown callback observed (incomplete, not success)'
