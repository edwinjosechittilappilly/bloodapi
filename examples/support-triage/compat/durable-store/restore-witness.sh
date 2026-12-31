#!/bin/sh
# Disposable synthetic transaction and restore experiment; not an application adapter.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-restore-witness.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_store_proof.main -o "$d/proof"
db=$d/store.db
run() { "$d/proof" "$db" "$1"; }
expect() {
  actual=$(run "$2")
  if [ "$actual" != "$3" ]; then printf 'FAIL %s: expected %s, got %s\n' "$1" "$3" "$actual" >&2; exit 1; fi
  printf 'PASS %s: %s\n' "$1" "$actual"
}
# All values are synthetic normalized identities, not webhook bytes or verification.
run "CREATE TABLE inbox(provider TEXT NOT NULL, delivery TEXT NOT NULL, identity TEXT NOT NULL, PRIMARY KEY(provider,delivery)); CREATE TABLE outbox(provider TEXT NOT NULL, delivery TEXT NOT NULL, PRIMARY KEY(provider,delivery)); CREATE TABLE ticket(id TEXT PRIMARY KEY, body TEXT NOT NULL, generation INTEGER NOT NULL, fence INTEGER NOT NULL); CREATE TABLE approvals(id TEXT PRIMARY KEY, state TEXT NOT NULL); INSERT INTO ticket VALUES('ticket-1','original',1,1); INSERT INTO approvals VALUES('approval-1','active');"
expect journal-mode 'PRAGMA journal_mode=WAL;' wal
# Simulate failure before acknowledgment by explicitly rolling back both writes.
run "BEGIN IMMEDIATE; INSERT INTO inbox VALUES('source-a','event-1','normalized-a'); INSERT INTO outbox VALUES('source-a','event-1'); ROLLBACK;"
expect rollback-reopen "SELECT (SELECT count(*) FROM inbox)||':'||(SELECT count(*) FROM outbox);" '0:0'
# Retry the exact event and commit before the (simulated lost) acknowledgment.
run "BEGIN IMMEDIATE; INSERT INTO inbox SELECT 'source-a','event-1','normalized-a' WHERE NOT EXISTS (SELECT 1 FROM inbox WHERE provider='source-a' AND delivery='event-1'); INSERT INTO outbox SELECT 'source-a','event-1' WHERE changes()=1; COMMIT;"
receipt_state="SELECT (SELECT count(*) FROM inbox)||':'||(SELECT count(*) FROM outbox)||':'||(SELECT identity FROM inbox WHERE provider='source-a' AND delivery='event-1')||':'||(SELECT provider||':'||delivery FROM outbox);"
expect committed-reopen "$receipt_state" '1:1:normalized-a:source-a:event-1'
# A new process retries the exact committed event; no second work item is enqueued.
expect retry-after-lost-ack "BEGIN IMMEDIATE; INSERT INTO inbox SELECT 'source-a','event-1','normalized-a' WHERE NOT EXISTS (SELECT 1 FROM inbox WHERE provider='source-a' AND delivery='event-1'); SELECT changes(); INSERT INTO outbox SELECT 'source-a','event-1' WHERE changes()=1; COMMIT;" 0
expect retry-state "$receipt_state" '1:1:normalized-a:source-a:event-1'
if run "INSERT INTO inbox VALUES('source-a','event-1','normalized-a');" >"$d/duplicate.out" 2>"$d/duplicate.err"; then
  echo 'FAIL duplicate inbox accepted' >&2; exit 1
fi
if [ -s "$d/duplicate.out" ] || ! grep -qx 'bsqlite: constraint failed' "$d/duplicate.err"; then
  echo 'FAIL duplicate inbox did not report a constraint failure' >&2; exit 1
fi
printf 'PASS inbox-unique: rejected\n'
# Copy the closed main file only after its writer checkpointed and removed
# SQLite sidecars. This is not a live WAL backup.
require_closed() {
  for suffix in -wal -shm -journal; do
    if [ -e "$db$suffix" ] || [ -L "$db$suffix" ]; then
      printf 'FAIL database still has sidecar %s\n' "$suffix" >&2
      exit 1
    fi
  done
}
require_closed
cp "$db" "$d/older.db"
# Independent scratch authority survives the restore. Its storage/atomicity is
# deliberately outside the restored DB; it is not a production authority.
authority=$d/authority.db
auth() { "$d/proof" "$authority" "$1"; }
auth "CREATE TABLE authority(id INTEGER PRIMARY KEY, generation INTEGER NOT NULL, approval_state TEXT NOT NULL); INSERT INTO authority VALUES(1,1,'active');"
# Issue a later claim after the backup, then revoke its approval independently.
run "BEGIN IMMEDIATE; UPDATE ticket SET fence=2 WHERE id='ticket-1' AND generation=1 AND fence=1; COMMIT;"
expect later-claim "SELECT generation||':'||fence FROM ticket WHERE id='ticket-1';" '1:2'
auth "BEGIN IMMEDIATE; UPDATE authority SET approval_state='revoked' WHERE id=1; COMMIT;"
run "UPDATE approvals SET state='revoked' WHERE id='approval-1';"
# Restore the actual older closed file, then advance surviving authority before
# reconciling the restored ticket and approval with dispatch still stopped.
require_closed
cp "$d/older.db" "$db"
expect older-backup-restored "SELECT (SELECT generation||':'||fence FROM ticket WHERE id='ticket-1')||':'||(SELECT state FROM approvals WHERE id='approval-1');" '1:1:active'
auth "BEGIN IMMEDIATE; UPDATE authority SET generation=generation+1 WHERE id=1; COMMIT;"
generation=$(auth "SELECT generation FROM authority WHERE id=1;")
approval=$(auth "SELECT approval_state FROM authority WHERE id=1;")
[ "$generation:$approval" = '2:revoked' ] || { echo 'FAIL surviving authority' >&2; exit 1; }
# Reissue fence 2 on purpose: generation, not a different fence, must stop the old claim.
run "BEGIN IMMEDIATE; UPDATE ticket SET generation=$generation, fence=2 WHERE id='ticket-1'; UPDATE approvals SET state='$approval' WHERE id='approval-1'; INSERT INTO approvals VALUES('approval-2','active'); COMMIT;"
guarded_write() {
  expect "$1" "BEGIN IMMEDIATE; UPDATE ticket SET body='$4' WHERE id='ticket-1' AND generation=$2 AND fence=$3 AND EXISTS (SELECT 1 FROM approvals WHERE id='$5' AND state='active'); SELECT changes(); COMMIT;" "$6"
}
ticket_state="SELECT generation||':'||fence||':'||body FROM ticket WHERE id='ticket-1';"
guarded_write stale-claim 1 2 stale approval-2 0
guarded_write revoked-approval 2 2 revoked approval-1 0
expect protected-ticket "$ticket_state" '2:2:original'
guarded_write current-approved-claim 2 2 current approval-2 1
expect final-reopen "$ticket_state" '2:2:current'
