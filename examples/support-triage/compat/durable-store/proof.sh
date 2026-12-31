#!/bin/sh
# Experimental adapter proof; no product or external state.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-bsqlite-proof.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_store_proof.main -o "$d/proof"
db=$d/proof.db
run() { "$d/proof" "$db" "$1"; }
expect() { actual=$(run "$2"); if [ "$actual" != "$3" ]; then printf 'FAIL %s: expected %s, got %s\n' "$1" "$3" "$actual" >&2; exit 1; fi; printf 'PASS %s: %s\n' "$1" "$actual"; }
run "CREATE TABLE runs(id TEXT PRIMARY KEY, fence INTEGER NOT NULL, checkpoint TEXT NOT NULL); CREATE TABLE keys(k TEXT PRIMARY KEY, input TEXT NOT NULL, run_id TEXT NOT NULL); CREATE TABLE outbox(run_id TEXT PRIMARY KEY); BEGIN; INSERT INTO runs VALUES('r1',1,'initial'); INSERT INTO keys VALUES('k1','input-a','r1'); INSERT INTO outbox VALUES('r1'); COMMIT;"
expect reopen "SELECT (SELECT count(*) FROM runs)||':'||(SELECT count(*) FROM keys)||':'||(SELECT count(*) FROM outbox)||':'||(SELECT run_id FROM keys WHERE k='k1' AND input='input-a');" '1:1:1:r1'
run "BEGIN; INSERT INTO runs VALUES('aborted',1,'initial'); INSERT INTO outbox VALUES('aborted'); ROLLBACK;"
expect rollback "SELECT (SELECT count(*) FROM runs WHERE id='aborted')||(SELECT count(*) FROM outbox WHERE run_id='aborted');" 00
if run "BEGIN; INSERT INTO keys VALUES('k1','other','r2'); COMMIT;" >"$d/duplicate.out" 2>"$d/duplicate.err"; then
    echo 'FAIL duplicate key unexpectedly accepted' >&2; exit 1
fi
if [ -s "$d/duplicate.out" ] || ! grep -qx 'bsqlite: constraint failed' "$d/duplicate.err"; then
    echo 'FAIL duplicate did not report a constraint failure' >&2; exit 1
fi
expect unique-key "SELECT count(*) FROM keys WHERE k='k1';" 1
run "BEGIN; UPDATE runs SET fence=2 WHERE id='r1' AND fence=1; COMMIT;"
expect stale-fence "BEGIN; UPDATE runs SET checkpoint='stale' WHERE id='r1' AND fence=1; SELECT changes(); COMMIT;" 0
expect current-fence "BEGIN; UPDATE runs SET checkpoint='fresh' WHERE id='r1' AND fence=2; SELECT changes(); COMMIT;" 1
expect final-reopen "SELECT fence||':'||checkpoint FROM runs WHERE id='r1';" '2:fresh'
native=$(sqlite3 -batch -bail -init /dev/null "$db" "SELECT fence||':'||checkpoint FROM runs WHERE id='r1';")
if [ "$native" != '2:fresh' ]; then echo "FAIL native SQLite reopen: $native" >&2; exit 1; fi
printf 'PASS native SQLite reopen: %s\n' "$native"
