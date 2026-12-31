#!/bin/sh
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
root=$(CDPATH= cd -- ../../.. && pwd)
BLOOD=${BLOOD:-blood}
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-isolated-deadline.XXXXXXXX")
server= client= watchdog=
cleanup() {
    status=$?
    if [ "$status" -ne 0 ] && [ -f "$d/log" ]; then cat "$d/log" >&2; fi
    [ -z "$client" ] || { kill "$client" 2>/dev/null || :; wait "$client" 2>/dev/null || :; }
    [ -z "$watchdog" ] || { kill "$watchdog" 2>/dev/null || :; wait "$watchdog" 2>/dev/null || :; }
    [ -z "$server" ] || { kill "$server" 2>/dev/null || :; wait "$server" 2>/dev/null || :; }
    rm -rf "$d"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
case $("$BLOOD" --version) in 'blood 0.0.25 '*) ;; *) echo 'expected Blood 0.0.25' >&2; exit 1 ;; esac
cp "$root/package.blood" "$root/package.lock" "$d/"
cp -R "$root/src" "$d/src"
mkdir "$d/fixture"
cp isolated_deadline_fixture.blood "$d/fixture/"
sed 's/members: \["."\]/members: [".", "fixture"]/' "$root/workspace.blood" >"$d/workspace.blood"
cat >"$d/fixture/package.blood" <<'MANIFEST'
Package {
    name: "isolated_deadline"
    deps: [
        Dep { name: "bloodapi", caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    ]
}
MANIFEST
(cd "$d" && "$BLOOD" --frozen pkg fetch && "$BLOOD" --frozen build triage_isolated_deadline.main -o "$d/listener")
BLOODAPI_EFFECT="$d/late" "$d/listener" >"$d/log" 2>&1 & server=$!
wait_count() {
    pattern=$1 target=$2 n=0
    while [ "$(grep -c "$pattern" "$d/log" || :)" -lt "$target" ]; do
        n=$((n + 1)); [ "$n" -lt 200 ] || { cat "$d/log" >&2; echo "missing $pattern" >&2; exit 1; }; sleep .01
    done
}
wait_count '^PORT ' 1
port=$(sed -n 's/^PORT //p' "$d/log")
request() { curl -sS --max-time 3 -o "$d/body" -w '%{http_code}' "$@"; }
[ "$(request "http://127.0.0.1:$port/health/ready")" = 200 ]
curl -sS --max-time 3 -X POST -w '%{http_code} %{time_total}' -o "$d/timeout-body" "http://127.0.0.1:$port/export/timeout" >"$d/timeout-result" & client=$!
wait_count '^WORKER_ENTER ' 1
pid=$(sed -n 's/^WORKER_ENTER pid=//p' "$d/log" | head -n 1)
kill -0 "$pid" 2>/dev/null || { echo 'worker was not alive' >&2; exit 1; }
[ "$(request -X POST "http://127.0.0.1:$port/export/complete")" = 503 ] || { echo 'capacity admission did not reject concurrent request' >&2; exit 1; }
wait "$client"; client=
[ "$(cat "$d/timeout-body")" = 'execution timed out' ]
awk '$1 != 504 || $2 < 0.3 || $2 > 1.5 { exit 1 }' "$d/timeout-result" || { echo 'execution deadline or status failed' >&2; exit 1; }
[ "$(request -X POST "http://127.0.0.1:$port/export/complete")" = 200 ] && [ "$(cat "$d/body")" = complete ]
wait_count '^WORKER_JOINED complete$' 1
curl -sS --max-time 3 -X POST -w '%{http_code} %{time_total}' -o "$d/drain-body" "http://127.0.0.1:$port/export/drain" >"$d/drain-result" & client=$!
wait_count '^WORKER_ENTER ' 3
[ "$(request -X POST "http://127.0.0.1:$port/fixture/drain")" = 200 ]
[ "$(request "http://127.0.0.1:$port/health/ready")" = 503 ]
[ "$(request "http://127.0.0.1:$port/health/live")" = 200 ]
[ "$(request -X POST "http://127.0.0.1:$port/export/complete")" = 503 ]
[ "$(request -X POST "http://127.0.0.1:$port/fixture/stop")" = 200 ]
wait "$client"; client=
[ "$(cat "$d/drain-body")" = 'canceled during drain' ]
awk '$1 != 503 || $2 > 1.5 { exit 1 }' "$d/drain-result" || { echo 'drain deadline or status failed' >&2; exit 1; }
[ "$(grep -c '^GROUP_ABSENT scope-held$' "$d/log")" -eq 2 ]
[ "$(grep -c '^WORKER_ENTER ' "$d/log")" -eq 3 ]
awk '
    /^WORKER_ENTER / { if (active) exit 1; active=1; aborted=0; confirmed=0; entered++ }
    /^NATIVE_DRAIN$/ { if (!active || entered != 3) exit 1; draining=1 }
    /^WORKER_ABORTED$/ { if (!active || (entered == 3 && !draining)) exit 1; aborted=1 }
    /^GROUP_ABSENT scope-held$/ { if (!active || !aborted) exit 1; confirmed=1; absent++ }
    /^SCOPE_CLEANUP$/ { if (!active || (aborted && !confirmed)) exit 1; active=0; cleanup++ }
    END { if (active || !draining || absent != 2 || cleanup != 3) exit 1 }
' "$d/log" || { echo 'scope ownership order failed' >&2; exit 1; }
sleep 2.2
[ ! -e "$d/late" ] || { echo 'late effect after cancellation' >&2; exit 1; }
( sleep 4; kill "$server" 2>/dev/null || : ) & watchdog=$!
wait "$server"; server=
kill "$watchdog" 2>/dev/null || :
wait "$watchdog" 2>/dev/null || :
watchdog=
[ "$(grep -c '^POOL_JOINED$' "$d/log")" -eq 1 ]
echo 'PASS isolated lifecycle execution timeout, capacity, drain cancellation, health, group absence and pool join'
