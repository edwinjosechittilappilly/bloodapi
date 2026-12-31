#!/bin/sh
# Run already-built binaries against the staged examples; the oracle remains independent.
set -eu
if [ "$#" -ne 4 ]; then
    echo "Usage: sh $0 CORE_CHECK TYPED_SERVER HELLO_SERVER HELLO_CLIENT" >&2
    exit 2
fi
observer=$1
listener=$2
hello=$3
client=$4
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-native-core.XXXXXXXX")
pid=
worker=
stop_tree() {
    root=$1
    [ -n "$root" ] || return 0
    # Capture descendants before signalling the parent, so they cannot escape
    # cleanup by being reparented when it exits.
    members=$(ps -A -o pid= -o ppid= | awk -v root="$root" '
        { pid[NR] = $1; parent[NR] = $2 }
        END {
            found[root] = 1
            for (pass = 0; pass < NR; pass++) {
                changed = 0
                for (i = 1; i <= NR; i++)
                    if ((parent[i] in found) && !(pid[i] in found)) {
                        found[pid[i]] = 1
                        changed = 1
                    }
                if (!changed) break
            }
            for (id in found) print id
        }')
    kill -TERM $members 2>/dev/null || :
    tries=0
    while [ "$tries" -lt 20 ]; do
        alive=
        for member in $members; do
            if kill -0 "$member" 2>/dev/null; then alive=1; break; fi
        done
        [ -n "$alive" ] || break
        tries=$((tries + 1))
        sleep .05
    done
    kill -KILL $members 2>/dev/null || :
    wait "$root" 2>/dev/null || :
}
stop() { stop_tree "$pid"; pid=; }
cleanup() {
    trap - EXIT HUP INT TERM
    stop_tree "$worker"
    stop
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
run_worker() {
    "$@" & worker=$!
    if wait "$worker"; then
        worker=
    else
        status=$?
        worker=
        return "$status"
    fi
}
await_event() {
    pattern=$1
    log=$2
    attempts=0
    until grep -q "$pattern" "$log"; do
        if ! kill -0 "$pid" 2>/dev/null || [ "$attempts" -ge 100 ]; then
            echo 'Listener failed to announce its port' >&2
            cat "$log" >&2
            return 1
        fi
        attempts=$((attempts + 1)); sleep .05
    done
}
"$listener" >"$tmp/typed.out" 2>"$tmp/typed.log" & pid=$!
await_event '^PORT [0-9][0-9]*$' "$tmp/typed.log"
port=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$tmp/typed.log")
sed -n 's/^OPENAPI //p' "$tmp/typed.log" >"$tmp/openapi.json"
run_worker "$observer" "$port" "$tmp/openapi.json"
run_worker sh "$here/../typed-http/native-oracle/replay.sh" --live "$port" "$tmp/openapi.json"
stop
if grep -q 'fixture-output-canary' "$tmp/typed.log" "$tmp/typed.out"; then
    echo 'Output canary leaked in listener log' >&2
    exit 1
fi
"$hello" >"$tmp/hello.out" 2>"$tmp/hello.log" & pid=$!
await_event 'Listening on http://127.0.0.1:[0-9][0-9]*' "$tmp/hello.log"
port=$(sed -n 's/.*Listening on http:\/\/127\.0\.0\.1:\([0-9][0-9]*\).*/\1/p' "$tmp/hello.log")
run_worker "$client" "$port"
stop
echo 'PASS live core output redaction and Hello Ticket native client'
