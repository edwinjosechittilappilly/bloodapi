#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
blood=${BLOOD:-blood}
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-decision.XXXXXXXX")
pid=
cleanup() {
    [ -z "$pid" ] || kill "$pid" 2>/dev/null || :
    [ -z "$pid" ] || wait "$pid" 2>/dev/null || :
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/stage/fixture"
cp "$root/package.blood" "$root/package.lock" "$work/stage/"
cp -R "$root/src" "$work/stage/src"
cp "$here"/*.blood "$here/package.blood" "$work/stage/fixture/"
cp "$root/examples/support-triage/compat/replay_wire.blood" "$work/stage/fixture/"
printf 'namespace triage_replay\npub enum ProbeError { Unexpected { stage: str } }\n' > "$work/stage/fixture/probe_error.blood"
sed 's/members: \["\."\]/members: [".", "fixture"]/' "$root/workspace.blood" > "$work/stage/workspace.blood"
(
    cd "$work/stage"
    "$blood" pkg fetch
    "$blood" --frozen build decision_listener.main -o "$work/listener"
    "$blood" --frozen build decision_consumer.main -o "$work/consumer"
)
for mode in none timeout unavailable refusal invalid; do
    : > "$work/listener.log"
    "$work/listener" issuer "$mode" > "$work/listener.log" 2>&1 & pid=$!
    n=0
    while ! grep -q '^UNIX ' "$work/listener.log"; do
        if ! kill -0 "$pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/listener.log" >&2; exit 1; fi
        n=$((n + 1)); sleep .05
    done
    socket=$(sed -n 's/^UNIX //p' "$work/listener.log")
    "$work/consumer" "$socket" "$mode"
    kill "$pid"
    wait "$pid"
    pid=
    [ ! -e "$socket" ] || { echo 'Decision listener left its private socket behind' >&2; exit 1; }
done
