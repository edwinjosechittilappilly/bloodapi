#!/bin/sh
# Standalone native SSE probe. Run from any directory.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-native-stream.XXXXXXXX")
server=
proxy=
stop_child() {
    kill "$1" 2>/dev/null || :
    tries=0
    while kill -0 "$1" 2>/dev/null && [ "$tries" -lt 40 ]; do
        tries=$((tries + 1)); sleep .05
    done
    if kill -0 "$1" 2>/dev/null; then kill -KILL "$1" 2>/dev/null || :; fi
    wait "$1" 2>/dev/null || :
}
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$proxy" ]; then stop_child "$proxy"; fi
    if [ -n "$server" ]; then stop_child "$server"; fi
    rm -rf "$d"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
case "$#" in
    0)
        listener=$d/listener
        observer=$d/observer
        "$BLOOD" --frozen build triage_stream.main -o "$listener"
        "$BLOOD" --frozen build triage_stream_native.main -o "$observer"
        ;;
    2)
        listener=$1
        observer=$2
        ;;
    *)
        printf 'Usage: %s [LISTENER OBSERVER]\n' "${0##*/}" >&2
        exit 2
        ;;
esac
version=$(nginx -v 2>&1)
printf 'target=%s %s; %s\n' "$(uname -s)" "$(uname -m)" "$version"
"$listener" >"$d/listener.out" 2>"$d/listener.err" & server=$!
n=0
while ! grep -q '^PORT [0-9][0-9]*$' "$d/listener.err"; do
    kill -0 "$server" 2>/dev/null || { echo 'listener exited' >&2; exit 1; }
    [ "$n" -lt 100 ] || { echo 'listener startup timed out' >&2; exit 1; }
    n=$((n + 1)); sleep .05
done
upstream=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$d/listener.err" | head -n 1)
attempt=0
while :; do
    attempt=$((attempt + 1))
    port=$("$observer" free-port 2>&1)
    rm -f "$d/nginx.pid" "$d/error.log"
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
    while kill -0 "$proxy" 2>/dev/null && [ "$n" -lt 100 ]; do
        if [ -f "$d/nginx.pid" ] && [ "$(cat "$d/nginx.pid")" = "$proxy" ] &&
            lsof -nP -a -p "$proxy" -iTCP@127.0.0.1:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then
            break 2
        fi
        n=$((n + 1)); sleep .05
    done
    if [ "$attempt" -ge 3 ] || ! grep -q 'Address already in use' "$d/error.log" "$d/nginx.out" 2>/dev/null; then
        echo 'nginx could not own the loopback listener' >&2
        cat "$d/nginx.out" >&2
        exit 1
    fi
    stop_child "$proxy"; proxy=
done
status=0
"$observer" "$port" "$d/listener.err" || status=1
stop_child "$proxy"; proxy=
stop_child "$server"; server=

# Use a fresh fixture process for the deliberate assertion: the crash must
# not interfere with the proxied tests above.
"$listener" >"$d/trap.out" 2>"$d/trap.err" & server=$!
n=0
while ! grep -q '^PORT [0-9][0-9]*$' "$d/trap.err"; do
    kill -0 "$server" 2>/dev/null || { echo 'trap listener exited before startup' >&2; exit 1; }
    [ "$n" -lt 100 ] || { echo 'trap listener startup timed out' >&2; exit 1; }
    n=$((n + 1)); sleep .05
done
trap_port=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$d/trap.err" | head -n 1)
"$observer" trap "$trap_port" || status=1
n=0
while kill -0 "$server" 2>/dev/null && [ "$n" -lt 100 ]; do
    n=$((n + 1)); sleep .05
done
if kill -0 "$server" 2>/dev/null; then kill -KILL "$server" 2>/dev/null || :; fi
trap_status=0
wait "$server" || trap_status=$?
server=
if [ "$trap_status" -eq 101 ]; then
    echo 'PASS trap-exit: exit=101' >&2
else
    echo "FAIL trap-exit: exit=$trap_status" >&2
    status=1
fi
if grep -q 'blood trap: assertion_failed' "$d/trap.err"; then
    echo 'PASS trap-stderr: assertion_failed diagnostic observed' >&2
else
    echo 'FAIL trap-stderr: assertion_failed diagnostic missing' >&2
    cat "$d/trap.err" >&2
    status=1
fi
exit "$status"
