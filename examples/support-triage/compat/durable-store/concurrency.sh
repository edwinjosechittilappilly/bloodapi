#!/bin/sh
# Two separate Blood processes contend on a disposable WAL database; not a backend.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-bsqlite-race.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_store_proof.main -o "$d/proof"
db=$d/proof.db
run() { "$d/proof" "$db" "$1"; }
run "PRAGMA journal_mode=WAL; CREATE TABLE runs(id TEXT PRIMARY KEY, fence INTEGER NOT NULL, checkpoint TEXT NOT NULL); CREATE TABLE keys(tenant TEXT NOT NULL, caller TEXT NOT NULL, operation TEXT NOT NULL, k TEXT NOT NULL, input TEXT NOT NULL, run_id TEXT NOT NULL, PRIMARY KEY(tenant,caller,operation,k)); CREATE TABLE outbox(run_id TEXT PRIMARY KEY); CREATE TABLE padding(n INTEGER PRIMARY KEY);"
# Lengthen the transaction to expose actual nonblocking writer contention.
work=''
i=1
while [ "$i" -le 250 ]; do work="$work INSERT OR IGNORE INTO padding VALUES($i);"; i=$((i+1)); done
mkfifo "$d/start-a" "$d/start-b"
contend() {
  read -r start < "$d/start-$1"
  run "BEGIN IMMEDIATE; INSERT INTO runs SELECT '$1',1,'initial' WHERE NOT EXISTS (SELECT 1 FROM keys WHERE tenant='t' AND caller='c' AND operation='route' AND k='k'); INSERT INTO keys SELECT 't','c','route','k','input-a',id FROM runs WHERE id='$1'; INSERT INTO outbox SELECT id FROM runs WHERE id='$1'; $work COMMIT;" >"$d/$1.out" 2>"$d/$1.err"
}
contend a & a=$!
contend b & b=$!
printf 'go\n' >"$d/start-a"
printf 'go\n' >"$d/start-b"
sa=0; wait "$a" || sa=$?
sb=0; wait "$b" || sb=$?
printf 'writer statuses: %s %s\n' "$sa" "$sb"
printf 'writer errors: '; cat "$d/a.err" "$d/b.err"
printf 'bsqlite: database is locked\n' >"$d/locked.err"
for writer in a b; do
  case $writer in a) status=$sa ;; b) status=$sb ;; esac
  if [ "$status" -eq 0 ]; then
    [ ! -s "$d/$writer.err" ] || { echo "FAIL writer $writer succeeded with stderr" >&2; exit 1; }
  else
    cmp -s "$d/locked.err" "$d/$writer.err" || { echo "FAIL writer $writer exited $status without the expected lock error" >&2; exit 1; }
  fi
done
[ "$sa" -eq 0 ] || [ "$sb" -eq 0 ] || { echo 'FAIL neither writer committed' >&2; exit 1; }
# Retry a contended admission in a new process and resolve the original key.
replay=$(run "BEGIN IMMEDIATE; SELECT run_id FROM keys WHERE tenant='t' AND caller='c' AND operation='route' AND k='k' AND input='input-a'; COMMIT;")
[ "$replay" = a ] || [ "$replay" = b ] || { echo "FAIL replay: $replay" >&2; exit 1; }
printf 'PASS reopened replay: %s\n' "$replay"
state=$(run "SELECT (SELECT count(*) FROM runs)||':'||(SELECT count(*) FROM keys)||':'||(SELECT count(*) FROM outbox);")
[ "$state" = '1:1:1' ] || { echo "FAIL admission state: $state" >&2; exit 1; }
printf 'PASS reopened admission: %s\n' "$state"
run "BEGIN IMMEDIATE; UPDATE runs SET fence=2 WHERE fence=1; COMMIT;"
stale=$(run "BEGIN IMMEDIATE; UPDATE runs SET checkpoint='stale' WHERE fence=1; SELECT changes(); COMMIT;")
fresh=$(run "BEGIN IMMEDIATE; UPDATE runs SET checkpoint='fresh' WHERE fence=2; SELECT changes(); COMMIT;")
state=$(run "SELECT fence||':'||checkpoint FROM runs;")
[ "$stale:$fresh:$state" = '0:1:2:fresh' ] || { echo "FAIL fence: $stale:$fresh:$state" >&2; exit 1; }
printf 'PASS reopened fence: %s:%s:%s\n' "$stale" "$fresh" "$state"
