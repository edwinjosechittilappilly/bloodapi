#!/bin/sh
# Provisional native SQLite semantics experiment, not a BloodAPI backend.
set -eu
umask 077
dir=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-durable-proof.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
db=$dir/proof.db
sql() { sqlite3 -batch -bail -init /dev/null -cmd '.timeout 5000' "$db" "$1"; }
expect() { actual=$(sql "$2"); if [ "$actual" != "$3" ]; then printf 'FAIL %s: expected %s, got %s\n' "$1" "$3" "$actual" >&2; exit 1; fi; printf 'PASS %s: %s\n' "$1" "$actual"; }
printf 'SQLite %s\n' "$(sqlite3 -batch -init /dev/null --version)"
expect wal-mode "PRAGMA journal_mode=WAL;" wal
sql "PRAGMA synchronous=FULL;
CREATE TABLE runs (id TEXT PRIMARY KEY, fence INTEGER NOT NULL DEFAULT 0, checkpoint TEXT NOT NULL DEFAULT 'initial');
CREATE TABLE keys (tenant TEXT NOT NULL, caller TEXT NOT NULL, operation TEXT NOT NULL, key TEXT NOT NULL, input TEXT NOT NULL, run_id TEXT NOT NULL REFERENCES runs(id), PRIMARY KEY(tenant,caller,operation,key));
CREATE TABLE outbox (run_id TEXT PRIMARY KEY REFERENCES runs(id));" >/dev/null
# A failed, uncommitted admission must leave neither its run nor its work.
sql "PRAGMA foreign_keys=ON; BEGIN IMMEDIATE; INSERT INTO runs(id) VALUES('aborted'); INSERT INTO outbox VALUES('aborted'); ROLLBACK;"
expect rollback "SELECT (SELECT count(*) FROM runs)||(SELECT count(*) FROM outbox);" 00
# Two independent processes race for the same scope and input. BEGIN IMMEDIATE
# serializes the read/insert sequence; each candidate is distinct.
admit() {
  sql "PRAGMA foreign_keys=ON; PRAGMA synchronous=FULL; BEGIN IMMEDIATE;
INSERT INTO runs(id) SELECT '$1' WHERE NOT EXISTS (SELECT 1 FROM keys WHERE tenant='t' AND caller='c' AND operation='route' AND key='k');
INSERT INTO keys SELECT 't','c','route','k','input-a',id FROM runs WHERE id='$1';
INSERT INTO outbox SELECT id FROM runs WHERE id='$1'; COMMIT;"
}
admit candidate-a & a=$!
admit candidate-b & b=$!
wait "$a"
wait "$b"
expect concurrent-admission "SELECT (SELECT count(*) FROM runs)||':'||(SELECT count(*) FROM keys)||':'||(SELECT count(*) FROM outbox);" 1:1:1
winner=$(sql "SELECT run_id FROM keys WHERE tenant='t' AND caller='c' AND operation='route' AND key='k';")
# Simulate a lost response after COMMIT: reconnect and replay the key.
expect lost-response-replay "SELECT run_id FROM keys WHERE tenant='t' AND caller='c' AND operation='route' AND key='k' AND input='input-a';" "$winner"
expect changed-input-conflict "SELECT CASE WHEN input != 'input-b' THEN 'conflict' ELSE 'match' END FROM keys WHERE tenant='t' AND caller='c' AND operation='route' AND key='k';" conflict
# Worker A owns fence 1. Worker B supersedes it with 2; A must affect zero rows.
sql "BEGIN IMMEDIATE; UPDATE runs SET fence=fence+1 WHERE id='$winner'; COMMIT; BEGIN IMMEDIATE; UPDATE runs SET fence=fence+1 WHERE id='$winner'; COMMIT;"
expect stale-worker "BEGIN IMMEDIATE; UPDATE runs SET checkpoint='stale' WHERE id='$winner' AND fence=1; SELECT changes(); COMMIT;" 0
expect current-worker "BEGIN IMMEDIATE; UPDATE runs SET checkpoint='fresh' WHERE id='$winner' AND fence=2; SELECT changes(); COMMIT;" 1
expect final-checkpoint "SELECT fence||':'||checkpoint FROM runs WHERE id='$winner';" 2:fresh
