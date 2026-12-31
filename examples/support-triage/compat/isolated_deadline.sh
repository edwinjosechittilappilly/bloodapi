#!/bin/sh
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
root=$(CDPATH= cd -- ../../.. && pwd)
BLOOD=${BLOOD:-blood}
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-isolated-deadline.XXXXXXXX")
server= client= watchdog= fifo_timeout= fifo_complete= fifo_drain= injected_pid= verified_injected=0
fifo_wait() {
    watched=$1
    ( trap - HUP INT TERM; sleep 3; kill "$watched" 2>/dev/null || : ) & guard=$!
    result=0
    wait "$watched" || result=$?
    kill "$guard" 2>/dev/null || :
    wait "$guard" 2>/dev/null || :
    [ "$result" -eq 0 ]
}
group_status() {
    own=$(/bin/sh -c 'ps -p $$ -o pgid=') || return 2
    groups=$(ps -axo pgid=) || return 2
    printf '%s\n' "$groups" | awk -v target="$1" -v own="$own" '
        BEGIN { own += 0; target += 0; if (own <= 0 || target <= 0) exit 2 }
        { if ($1 == own) seen=1; if ($1 == target) found=1 }
        END { if (!seen) exit 2; if (found) exit 1 }
    '
}
cleanup() {
    status=$?
    cleanup_failed=0
    trap - EXIT
    if [ "$status" -ne 0 ] && [ -f "$d/log" ]; then cat "$d/log" >&2; fi
    [ -z "$client" ] || { kill "$client" 2>/dev/null || :; wait "$client" 2>/dev/null || :; }
    [ -z "$watchdog" ] || { kill "$watchdog" 2>/dev/null || :; wait "$watchdog" 2>/dev/null || :; }
    [ -z "$server" ] || { kill "$server" 2>/dev/null || :; wait "$server" 2>/dev/null || :; }
    if [ -f "$d/log" ]; then
        awk '/^WORKER_SPAWN pid=/ { p=$2; sub("pid=", "", p); active[p]=1 }
             /^WORKER_JOINED pid=/ || /^GROUP_ABSENT pid=/ { p=$2; sub("pid=", "", p); delete active[p] }
             END { for (p in active) print p }' "$d/log" >"$d/owned"
        while IFS= read -r pgid; do
            case "$pgid" in ''|*[!0-9]*) echo 'invalid owned process group' >&2; status=1; cleanup_failed=1; continue ;; esac
            observed=0
            group_status "$pgid" || observed=$?
            if [ "$observed" -eq 1 ]; then
                if kill -s KILL -- "-$pgid" 2>/dev/null; then
                    n=0
                    while :; do
                        observed=0
                        group_status "$pgid" || observed=$?
                        [ "$observed" -ne 1 ] && break
                        n=$((n + 1))
                        [ "$n" -lt 100 ] || break
                        sleep .02
                    done
                else
                    observed=0
                    group_status "$pgid" || observed=$?
                    [ "$observed" -eq 0 ] || echo "failed to signal owned group: $pgid" >&2
                fi
            fi
            if [ "$observed" -ne 0 ]; then echo "owned group cleanup failed: $pgid" >&2; status=1; cleanup_failed=1
            elif [ -n "$injected_pid" ] && [ "$pgid" = "$injected_pid" ]; then verified_injected=1
            fi
        done <"$d/owned"
    fi
    if [ "${BLOODAPI_INJECT_FAILURE:-}" = 1 ]; then
        if [ -z "$injected_pid" ] || [ "$verified_injected" -ne 1 ]; then
            echo 'injected worker was not enrolled and verified' >&2; status=1; cleanup_failed=1
        elif [ -z "$fifo_timeout" ] || ! fifo_wait "$fifo_timeout"; then
            echo 'injected worker output did not reach EOF' >&2; status=1; cleanup_failed=1
        else
            fifo_timeout=
        fi
        sleep 2.2
        if [ -e "$d/late-timeout" ] || [ -s "$d/output-timeout" ]; then echo 'late effect after failure cleanup' >&2; status=1; cleanup_failed=1; fi
        if [ "$cleanup_failed" -eq 0 ]; then echo 'PASS injected failure cleanup: group absent and no late effect' >&2; fi
    fi
    for fifo in "$fifo_timeout" "$fifo_complete" "$fifo_drain"; do
        [ -z "$fifo" ] || { kill "$fifo" 2>/dev/null || :; wait "$fifo" 2>/dev/null || :; }
    done
    rm -rf "$d"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
pin=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9.]*\)"[[:space:]]*$/\1/p' "$root/workspace.blood")
case $("$BLOOD" --version) in "blood $pin"|"blood $pin "*) ;; *) echo "expected Blood workspace pin $pin" >&2; exit 1 ;; esac
cp "$root/package.blood" "$root/package.lock" "$d/"
cp -R "$root/src" "$d/src"
cp -R isolated "$d/fixture"
sed 's/members: \["."\]/members: [".", "fixture"]/' "$root/workspace.blood" >"$d/workspace.blood"
(cd "$d" && "$BLOOD" --frozen pkg fetch && "$BLOOD" --frozen build triage_isolated_deadline.main -o "$d/listener" && "$BLOOD" --frozen build triage_isolated_deadline_observer.main -o "$d/observer")
for kind in timeout complete drain; do mkfifo "$d/late-$kind.pipe"; done
cat "$d/late-timeout.pipe" >"$d/output-timeout" & fifo_timeout=$!
cat "$d/late-complete.pipe" >"$d/output-complete" & fifo_complete=$!
cat "$d/late-drain.pipe" >"$d/output-drain" & fifo_drain=$!
BLOODAPI_EFFECT="$d/late" "$d/listener" >"$d/log" 2>&1 & server=$!
wait_count() {
    pattern=$1 target=$2 n=0
    while [ "$(grep -c "$pattern" "$d/log" || :)" -lt "$target" ]; do
        n=$((n + 1)); [ "$n" -lt 200 ] || { cat "$d/log" >&2; echo "missing $pattern" >&2; exit 1; }; sleep .01
    done
}
wait_count '^PORT ' 1
port=$(sed -n 's/^PORT //p' "$d/log")
request() { curl -sS --max-time 4 -o "$d/body" -w '%{http_code}' "$@"; }
[ "$(request "http://127.0.0.1:$port/health/ready")" = 200 ]
"$d/observer" "$port" /export/timeout 504 'execution timed out' 300000000 1500000000 >"$d/timeout-result" 2>&1 & client=$!
wait_count '^WORKER_ENTER ' 1
pid=$(sed -n 's/^WORKER_ENTER pid=//p' "$d/log" | head -n 1)
kill -0 "$pid" 2>/dev/null || { echo 'worker was not alive' >&2; exit 1; }
if [ "${BLOODAPI_INJECT_FAILURE:-}" = 1 ]; then injected_pid=$pid; echo 'injecting failure with active worker' >&2; exit 1; fi
[ "$(request -X POST "http://127.0.0.1:$port/export/complete")" = 503 ] || { echo 'capacity admission did not reject concurrent request' >&2; exit 1; }
wait "$client" || { cat "$d/timeout-result" >&2; exit 1; }; client=
fifo_wait "$fifo_timeout" || { echo 'timeout output did not reach EOF' >&2; exit 1; }; fifo_timeout=
[ ! -s "$d/output-timeout" ] || { echo 'timeout emitted delayed output' >&2; exit 1; }
"$d/observer" "$port" /export/complete 200 complete 1900000000 4000000000 || { echo 'recovery wire response failed' >&2; exit 1; }
fifo_wait "$fifo_complete" || { echo 'positive output did not reach EOF' >&2; exit 1; }; fifo_complete=
printf 'LATE_SENTINEL\n' >"$d/expected-output"
cmp "$d/expected-output" "$d/output-complete" || { echo 'positive output sentinel missing' >&2; exit 1; }
[ "$(cat "$d/late-complete")" = late ] || { echo 'positive control effect missing' >&2; exit 1; }
wait_count '^WORKER_JOINED pid=' 1
"$d/observer" "$port" /export/drain 503 'canceled during drain' 0 4000000000 >"$d/drain-result" 2>&1 & client=$!
wait_count '^WORKER_ENTER ' 3
[ "$(request -X POST "http://127.0.0.1:$port/fixture/drain")" = 200 ]
[ "$(request "http://127.0.0.1:$port/health/ready")" = 503 ]
[ "$(request "http://127.0.0.1:$port/health/live")" = 200 ]
[ "$(request -X POST "http://127.0.0.1:$port/export/complete")" = 503 ]
[ "$(request -X POST "http://127.0.0.1:$port/fixture/stop")" = 200 ]
wait_count '^NATIVE_DRAIN ns=' 1
wait "$client" || { cat "$d/drain-result" >&2; exit 1; }; client=
drain_start=$(sed -n 's/^NATIVE_DRAIN ns=\([0-9][0-9]*\)$/\1/p' "$d/log")
drain_eof=$(sed -n 's/^PASS response through EOF ns=\([0-9][0-9]*\)$/\1/p' "$d/drain-result")
[ -n "$drain_start" ] && [ -n "$drain_eof" ] || { echo 'missing native stop or wire EOF timestamp' >&2; exit 1; }
drain_elapsed=$((drain_eof - drain_start))
[ "$drain_elapsed" -ge 500000000 ] && [ "$drain_elapsed" -le 1500000000 ] ||
    { echo "wire drain from native stop to EOF outside bounds: ${drain_elapsed}ns" >&2; exit 1; }
fifo_wait "$fifo_drain" || { echo 'drain output did not reach EOF' >&2; exit 1; }; fifo_drain=
[ ! -s "$d/output-drain" ] || { echo 'drain emitted delayed output' >&2; exit 1; }
awk -F= '/^DRAIN_EXPIRED elapsed=/ { found++; if ($2 < 500000000 || $2 > 1300000000) exit 1 } END { if (found != 1) exit 1 }' "$d/log" || { echo 'drain fallback elapsed outside bounds' >&2; exit 1; }
[ "$(grep -c '^GROUP_ABSENT pid=.* scope-held$' "$d/log")" -eq 2 ]
[ "$(grep -c '^WORKER_ENTER ' "$d/log")" -eq 3 ]
awk '
    /^WORKER_ENTER / { if (active) exit 1; active=1; aborted=0; confirmed=0; entered++ }
    /^NATIVE_DRAIN ns=/ { if (!active || entered != 3 || draining) exit 1; draining=1 }
    /^DRAIN_COUNTDOWN$/ { if (!active || !draining || ++countdown != 1) exit 1 }
    /^WORKER_ABORTED$/ { if (!active || (entered == 3 && !countdown)) exit 1; aborted=1 }
    /^GROUP_ABSENT pid=.* scope-held$/ { if (!active || !aborted) exit 1; confirmed=1; absent++ }
    /^SCOPE_CLEANUP$/ { if (!active || (aborted && !confirmed)) exit 1; active=0; cleanup++ }
    END { if (active || !draining || countdown != 1 || absent != 2 || cleanup != 3) exit 1 }
' "$d/log" || { echo 'scope ownership order failed' >&2; exit 1; }
sleep 2.2
[ ! -e "$d/late-timeout" ] && [ ! -e "$d/late-drain" ] || { echo 'late effect after cancellation' >&2; exit 1; }
( trap - HUP INT TERM; sleep 4; kill "$server" 2>/dev/null || : ) & watchdog=$!
wait "$server"; server=
kill "$watchdog" 2>/dev/null || :
wait "$watchdog" 2>/dev/null || :
watchdog=
[ "$(grep -c '^POOL_JOINED$' "$d/log")" -eq 1 ]
echo 'PASS isolated lifecycle execution timeout, capacity, drain cancellation, health, group absence and pool join'
