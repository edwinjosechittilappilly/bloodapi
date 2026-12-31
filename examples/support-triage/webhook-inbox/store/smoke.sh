#!/bin/sh
set -eu
cd "$(dirname "$0")"
BLOOD=${BLOOD:-blood}
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/inbox-native.XXXXXXXX")
trap 'rm -rf "$d"' EXIT HUP INT TERM
"$BLOOD" build --frozen webhook_inbox_store.main -o "$d/store"
run() { "$d/store" "$1" "$d/db"; }
expect() { got=$(run "$1"); [ "$got" = "$2" ] || { echo "FAIL $1: $got" >&2; exit 1; }; echo "PASS $1: $got"; }
if run missing >/dev/null 2>&1; then echo 'FAIL missing DB' >&2; exit 1; fi
[ ! -e "$d/db" ] || { echo 'FAIL silently created DB' >&2; exit 1; }
expect setup setup
expect admit accepted
expect admit duplicate
expect body conflict
expect delivery conflict
expect event conflict
expect timestamp conflict
expect ticket denied
expect revision conflict
expect tenant accepted
expect wrong-scope no-work
sqlite3 "$d/db" "UPDATE ticket SET revision=5 WHERE tenant='tenant-b';"
expect stale rejected
sqlite3 "$d/db" "UPDATE ticket SET revision=6, permitted=0 WHERE tenant='tenant-b';"
expect denied rejected
expect tenant denied
sqlite3 "$d/db" "UPDATE ticket SET permitted=1 WHERE tenant='tenant-b';"
expect tenant duplicate
expect consume applied
expect consume no-work
expect admit duplicate
expect verify verified
state=$(sqlite3 "$d/db" "SELECT (SELECT count(*) FROM inbox),(SELECT count(*) FROM pending),(SELECT count(*) FROM effect),(SELECT count(*) FROM inbox WHERE hex(payload)='007FFF'),(SELECT count(*) FROM ticket WHERE tenant='tenant-a' AND revision=7),(SELECT count(*) FROM ticket WHERE tenant='tenant-b' AND revision=6);")
[ "$state" = '2|1|1|2|1|1' ] || { echo "FAIL reopen: $state" >&2; exit 1; }
echo "PASS direct-reopen: $state"
