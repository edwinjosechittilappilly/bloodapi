#!/bin/sh
# Disposable fixture policy and closed-file migration rehearsal; not an adapter.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-migration-retention.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_store_proof.main -o "$d/sql"
"$BLOOD" build --frozen durable_migration_guard.main -o "$d/guard"
db=$d/old.db
run() { "$d/sql" "$db" "$1"; }
expect() {
  actual=$(run "$2")
  if [ "$actual" != "$3" ]; then printf 'FAIL %s: expected %s, got %s\n' "$1" "$3" "$actual" >&2; exit 1; fi
  printf 'PASS %s: %s\n' "$1" "$actual"
}
# Every call opens and closes bsqlite; default rollback journal, not a live WAL copy.
run "PRAGMA foreign_keys=ON; CREATE TABLE schema_version(id INTEGER PRIMARY KEY,version INTEGER NOT NULL); INSERT INTO schema_version VALUES(1,1); CREATE TABLE runs(id TEXT PRIMARY KEY,tenant TEXT NOT NULL,finished INTEGER NOT NULL); INSERT INTO runs VALUES('eligible','t',1);"
cp "$db" "$d/closed-v1.db"
# Force a real SQL constraint error after the first DDL step inside the transaction.
if run "BEGIN IMMEDIATE; CREATE TABLE migration_marker(id INTEGER PRIMARY KEY); INSERT INTO schema_version VALUES(1,2); UPDATE schema_version SET version=2 WHERE id=1; COMMIT;" >"$d/fail.out" 2>"$d/fail.err"; then
  echo 'FAIL broken forward migration committed' >&2; exit 1
fi
if [ -s "$d/fail.out" ] || ! grep -qx 'bsqlite: constraint failed' "$d/fail.err"; then echo 'FAIL unexpected migration error' >&2; exit 1; fi
expect failed-migration-reopened "SELECT (SELECT version FROM schema_version WHERE id=1)||':'||(SELECT count(*) FROM runs WHERE id='eligible')||':'||(SELECT count(*) FROM sqlite_schema WHERE name='migration_marker');" '1:1:0'
run "INSERT INTO runs VALUES('old-still-writable','t',1);"
expect old-schema-still-usable "SELECT (SELECT version FROM schema_version WHERE id=1)||':'||(SELECT count(*) FROM runs WHERE id='old-still-writable');" '1:1'
# Rehearse the successful forward migration on an independent closed backup copy.
db=$d/migrated.db
cp "$d/closed-v1.db" "$db"
run "PRAGMA foreign_keys=ON; BEGIN IMMEDIATE; ALTER TABLE runs ADD COLUMN label TEXT NOT NULL DEFAULT 'v2'; CREATE TABLE keys(k TEXT PRIMARY KEY,run_id TEXT NOT NULL REFERENCES runs(id),expires INTEGER NOT NULL); CREATE TABLE approvals(id TEXT PRIMARY KEY,run_id TEXT NOT NULL REFERENCES runs(id),state TEXT NOT NULL); CREATE TABLE effects(id TEXT PRIMARY KEY,run_id TEXT NOT NULL REFERENCES runs(id),state TEXT NOT NULL); CREATE TABLE permits(actor TEXT NOT NULL,tenant TEXT NOT NULL,PRIMARY KEY(actor,tenant)); UPDATE schema_version SET version=2 WHERE id=1; COMMIT;"
expect migrated-copy-reopened "SELECT (SELECT version FROM schema_version WHERE id=1)||':'||(SELECT label FROM runs WHERE id='eligible');" '2:v2'
"$d/guard" "$db"
expect known-version-writer "SELECT label FROM runs WHERE id='eligible';" 'guarded-write'
# Create a genuinely newer shape, close it and compare its bytes after refusal.
cp "$db" "$d/newer.db"
db=$d/newer.db
run "BEGIN IMMEDIATE; ALTER TABLE runs ADD COLUMN future TEXT NOT NULL DEFAULT 'v3'; UPDATE schema_version SET version=3 WHERE id=1; COMMIT;"
cp "$db" "$d/newer-before.db"
status=0; "$d/guard" "$db" >"$d/guard.out" 2>"$d/guard.err" || status=$?
if [ "$status" -ne 3 ] || [ -s "$d/guard.out" ] || ! grep -qx 'refused schema version 3' "$d/guard.err" || ! cmp -s "$db" "$d/newer-before.db"; then
  echo 'FAIL newer version guard or unchanged database' >&2; exit 1
fi
expect newer-shape-reopened "SELECT (SELECT version FROM schema_version WHERE id=1)||':'||(SELECT future FROM runs WHERE id='eligible')||':'||(SELECT label FROM runs WHERE id='eligible');" '3:v3:guarded-write'
printf 'PASS newer-writer-refused: unchanged\n'
db=$d/migrated.db
# Verify FK enforcement on a new connection, plus typed engine integrity checks.
if run "PRAGMA foreign_keys=ON; INSERT INTO keys VALUES('orphan','missing',99);" >"$d/fk.out" 2>"$d/fk.err"; then echo 'FAIL orphan accepted' >&2; exit 1; fi
if [ -s "$d/fk.out" ] || ! grep -qx 'bsqlite: constraint failed' "$d/fk.err"; then echo 'FAIL unexpected FK error' >&2; exit 1; fi
expect reopened-foreign-keys "PRAGMA foreign_keys=ON; PRAGMA foreign_keys;" 1
expect integrity "PRAGMA integrity_check;" ok
expect foreign-key-check "PRAGMA foreign_keys=ON; PRAGMA foreign_key_check;" ''
# Synthetic sample policy at fixed time 100. Active, foreign-tenant, unexpired
# key, pending approval, and unknown effect each independently block deletion.
run "PRAGMA foreign_keys=ON; BEGIN IMMEDIATE; INSERT INTO permits VALUES('alice','t'); INSERT INTO runs(id,tenant,finished) VALUES('key-held','t',1),('approval-held','t',1),('effect-held','t',1),('active','t',0),('other-tenant','other',1),('boundary','t',1); INSERT INTO keys VALUES('fresh','key-held',101),('old','eligible',99),('at-boundary','boundary',100); INSERT INTO approvals VALUES('pending','approval-held','pending'),('resolved-approval','eligible','resolved'); INSERT INTO effects VALUES('unknown','effect-held','unknown'),('resolved-effect','eligible','resolved'); COMMIT;"
# A mid-transaction error must undo already-issued child deletions.
if run "PRAGMA foreign_keys=ON; BEGIN IMMEDIATE; DELETE FROM keys WHERE k='old'; INSERT INTO schema_version VALUES(1,2); COMMIT;" >"$d/retention-fail.out" 2>"$d/retention-fail.err"; then
  echo 'FAIL broken retention committed' >&2; exit 1
fi
if [ -s "$d/retention-fail.out" ] || ! grep -qx 'bsqlite: constraint failed' "$d/retention-fail.err"; then echo 'FAIL unexpected retention error' >&2; exit 1; fi
expect retention-rollback-reopened "SELECT (SELECT count(*) FROM runs)||':'||(SELECT count(*) FROM keys WHERE k='old');" '7:1'
# Candidate materialization and child/run deletion are one transaction. All
# authorization inputs below are fixed fixture literals, not untrusted SQL.
sweep() {
  actor=$1
  run "PRAGMA foreign_keys=ON; BEGIN IMMEDIATE; CREATE TABLE deletion_candidates(id TEXT PRIMARY KEY); INSERT INTO deletion_candidates SELECT r.id FROM runs r WHERE r.tenant='t' AND r.finished=1 AND EXISTS (SELECT 1 FROM permits p WHERE p.actor='$actor' AND p.tenant=r.tenant) AND NOT EXISTS (SELECT 1 FROM keys k WHERE k.run_id=r.id AND k.expires>100) AND NOT EXISTS (SELECT 1 FROM approvals a WHERE a.run_id=r.id AND a.state='pending') AND NOT EXISTS (SELECT 1 FROM effects e WHERE e.run_id=r.id AND e.state='unknown'); SELECT count(*) FROM deletion_candidates; DELETE FROM keys WHERE run_id IN (SELECT id FROM deletion_candidates); DELETE FROM approvals WHERE run_id IN (SELECT id FROM deletion_candidates); DELETE FROM effects WHERE run_id IN (SELECT id FROM deletion_candidates); DELETE FROM runs WHERE id IN (SELECT id FROM deletion_candidates); DROP TABLE deletion_candidates; COMMIT;"
}
actual=$(sweep mallory)
[ "$actual" = 0 ] || { echo "FAIL unauthorized candidates: $actual" >&2; exit 1; }
expect unauthorized-reopened "SELECT (SELECT count(*) FROM runs)||':'||(SELECT count(*) FROM keys)||':'||(SELECT count(*) FROM approvals)||':'||(SELECT count(*) FROM effects);" '7:3:2:2'
actual=$(sweep alice)
[ "$actual" = 2 ] || { echo "FAIL eligible candidates: $actual" >&2; exit 1; }
printf 'PASS authorized-eligible-deletion: %s\n' "$actual"
expect retention-reopened "SELECT (SELECT count(*) FROM runs)||':'||(SELECT count(*) FROM runs WHERE id IN ('eligible','boundary'))||':'||(SELECT count(*) FROM keys WHERE k='fresh' AND expires=101)||':'||(SELECT count(*) FROM approvals WHERE id='pending' AND state='pending')||':'||(SELECT count(*) FROM effects WHERE id='unknown' AND state='unknown')||':'||(SELECT count(*) FROM runs WHERE id IN ('active','other-tenant'));" '5:0:1:1:1:2'
expect retention-children "SELECT (SELECT count(*) FROM keys)||':'||(SELECT count(*) FROM approvals)||':'||(SELECT count(*) FROM effects);" '1:1:1'
expect post-retention-integrity "PRAGMA integrity_check;" ok
expect post-retention-foreign-keys "PRAGMA foreign_keys=ON; PRAGMA foreign_key_check;" ''
