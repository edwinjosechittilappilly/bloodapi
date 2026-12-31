#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
BLOOD=${BLOOD:-blood}
umask 077
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-quota.XXXXXXXX")
child=
cleanup() {
    if [ -n "$child" ]; then kill -TERM "$child" 2>/dev/null || :; wait "$child" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/examples/support-triage/quota"
cp -R "$root/src" "$work/src"
cp "$root/package.blood" "$root/package.lock" "$work/"
cp "$root/examples/support-triage/quota/main.blood" "$root/examples/support-triage/quota/package.blood" "$work/examples/support-triage/quota/"
sed 's@members: \["\."\]@members: [".", "examples/support-triage/quota"]@' "$root/workspace.blood" >"$work/workspace.blood"
(
    cd "$work"
    "$BLOOD" pkg fetch
    "$BLOOD" --frozen build quota_listener.main -o "$work/listener"
)
"$work/listener" "${1:-issuer}" "${2:-normal}" & child=$!
wait "$child"
child=
