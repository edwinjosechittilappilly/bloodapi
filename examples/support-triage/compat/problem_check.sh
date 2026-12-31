#!/bin/sh
# Run against a built support_triage.main fixture and the pinned Blood observer.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "Usage: $0 LISTENER [OBSERVER]" >&2
    exit 2
fi
case "$(uname -s)" in
    Darwin) stat_mode() { stat -f %Lp "$1"; } ;;
    Linux) stat_mode() { stat -c %a "$1"; } ;;
    *) echo 'Unsupported platform for private-directory verification.' >&2; exit 2 ;;
esac
listener=$1
BLOOD=${BLOOD:-blood}
if [ -n "${BLOODAPI_INGRESS_DIR:-}" ]; then
    d=$BLOODAPI_INGRESS_DIR/p
    mkdir -m 700 "$d"
else
    d=$(mktemp -d /tmp/bap.XXXXXXXX)
fi
server=
proxy=
synthetic=
stop_child() {
    kill "$1" 2>/dev/null || :
    n=0
    while kill -0 "$1" 2>/dev/null && [ "$n" -lt 40 ]; do n=$((n + 1)); sleep .05; done
    if kill -0 "$1" 2>/dev/null; then kill -KILL "$1" 2>/dev/null || :; fi
    wait "$1" 2>/dev/null || :
}
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$proxy" ]; then stop_child "$proxy"; fi
    if [ -n "$server" ]; then stop_child "$server"; fi
    if [ -n "$synthetic" ]; then stop_child "$synthetic"; fi
    rm -rf "$d"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ "$(stat_mode "$d")" = 700 ] || { echo 'fixture directory is not private' >&2; exit 1; }
if [ "$#" -eq 2 ]; then observer=$2; else
    observer=$d/observer
    "$BLOOD" --frozen build triage_problem_check.main -o "$observer"
fi
printf 'target=%s %s; %s\n' "$(uname -s)" "$(uname -m)" "$(nginx -v 2>&1)"
status=0
"$observer" synthetic-408 >"$d/synthetic.out" 2>"$d/synthetic.err" & synthetic=$!
n=0
while ! grep -q '^PORT [0-9][0-9]*$' "$d/synthetic.err"; do
    kill -0 "$synthetic" 2>/dev/null || { echo 'synthetic 408 listener exited' >&2; exit 1; }
    [ "$n" -lt 100 ] || { echo 'synthetic 408 listener timed out' >&2; exit 1; }
    n=$((n + 1)); sleep .05
done
synthetic_port=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$d/synthetic.err" | head -n 1)
if "$observer" check-408 "$synthetic_port"; then
    wait "$synthetic" || status=1
else
    status=1
    stop_child "$synthetic"
fi
synthetic=
BLOODAPI_PROXY_SOCKET="$d/upstream.sock" "$listener" >"$d/app.log" 2>&1 & server=$!
n=0
while ! grep -q '^UNIX ' "$d/app.log" || [ ! -S "$d/upstream.sock" ]; do
    kill -0 "$server" 2>/dev/null || { echo 'fixture exited before Unix startup' >&2; cat "$d/app.log" >&2; exit 1; }
    [ "$n" -lt 100 ] || { echo 'fixture startup timed out' >&2; exit 1; }
    n=$((n + 1)); sleep .05
done
attempt=0
while :; do
    attempt=$((attempt + 1))
    port=$("$observer" free-port 2>&1)
    rm -f "$d/nginx.pid" "$d/error.log"
    sh ./problem-nginx.sh "$d/upstream.sock" "$port" >"$d/nginx.conf"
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
"$observer" "$port" || status=1
stop_child "$proxy"; proxy=
stop_child "$server"; server=
for log in "$d/access.log" "$d/error.log" "$d/app.log"; do
    if [ ! -f "$log" ] || grep -q 'fixture-ingress-canary' "$log"; then
        echo "FAIL missing log or canary in ${log##*/}" >&2; status=1
    fi
done
entries=$(grep -c '^TICKET_HANDLER_ENTER$' "$d/app.log" || :)
if [ "$entries" != 2 ]; then echo "FAIL expected two real handler entries, got $entries" >&2; status=1; fi
if [ "$status" -eq 0 ]; then echo 'PASS private Unix upstream, correlated local refusals, deadlines and redacted logs'; fi
exit "$status"
