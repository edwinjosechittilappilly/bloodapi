#!/bin/sh
# Synthetic, quiesced local-history rehearsal; not a restore protocol or ingress.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
case $("$BLOOD" --version) in 'blood 0.0.25 '*) ;; *) echo 'requires Blood 0.0.25' >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-inbox-recovery.XXXXXXXX")
trap 'trap "" HUP INT TERM; rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_inbox_witness.main -o "$d/inbox"
"$BLOOD" build --frozen durable_store_proof.main -o "$d/sql"
db=$d/live.db
sql() { "$d/sql" "$db" "$1"; }
check() { actual=$("$d/inbox" "$1" "$db"); [ "$actual" = "$2" ] || { echo "FAIL $1: $actual" >&2; exit 1; }; printf 'PASS %s: %s\n' "$1" "$actual"; }
expect() { actual=$(sql "$2"); [ "$actual" = "$3" ] || { echo "FAIL $1: $actual" >&2; exit 1; }; printf 'PASS %s: %s\n' "$1" "$actual"; }
closed() { for suffix in -wal -shm -journal; do [ ! -e "$1$suffix" ] && [ ! -L "$1$suffix" ] || { echo 'Refusing SQLite copy with a sidecar' >&2; return 1; }; done; }
check effect-empty-setup effect-empty-setup
# A restored file is cold before it can be copied: never copy an open WAL.
sql 'UPDATE recovery_gate SET open=0 WHERE id=1;'
closed "$db"; cp "$db" "$d/older.db"
sql 'UPDATE recovery_gate SET open=1 WHERE id=1;'
check effect-duplicate created
check effect-pending effect-state:6:inbox1:work1:effect0
sql 'UPDATE recovery_gate SET open=0 WHERE id=1;'
closed "$db"; cp "$db" "$d/pending.db"
sql 'UPDATE recovery_gate SET open=1 WHERE id=1;'
check effect-retry effect-applied
check effect-done effect-state:7:inbox1:work0:effect1
sql 'UPDATE recovery_gate SET open=0 WHERE id=1;'
closed "$db"; cp "$db" "$d/done.db"
# These are trusted closed snapshots of this same local fixture, not a second
# mutable authority. Their completeness cannot be established after disk loss.
closed "$db"; cp "$d/older.db" "$db"
check effect-duplicate standby
check effect-retry standby
expect cold-state "SELECT (SELECT open FROM recovery_gate)||':'||(SELECT revision FROM ticket)||':'||(SELECT count(*) FROM inbox)||':'||(SELECT count(*) FROM work)||':'||(SELECT count(*) FROM effect);" '0:6:0:0:0'
# Validate both phases using the fixture's exact scoped IDs, BLOB, counts and
# revision checks. Missing/contradictory history may not open either path.
reconcile() {
  [ -f "$1" ] && [ -f "$2" ] || return 1
  closed "$db" && closed "$1" && closed "$2" || return 1
  [ "$("$d/inbox" effect-pending "$1" 2>/dev/null)" = 'effect-state:6:inbox1:work1:effect0' ] || return 1
  [ "$("$d/inbox" effect-done "$2" 2>/dev/null)" = 'effect-state:7:inbox1:work0:effect1' ] || return 1
  [ "$("$d/sql" "$2" 'SELECT open FROM recovery_gate WHERE id=1;')" = 0 ] || return 1
  cp "$2" "$db" || return 1
  # Recheck the reconstructed state before lifting the copied closed fence.
  [ "$("$d/inbox" effect-done "$db")" = 'effect-state:7:inbox1:work0:effect1' ] || return 1
  sql 'UPDATE recovery_gate SET open=1 WHERE id=1;'
}
if reconcile "$d/missing.db" "$d/done.db"; then echo 'FAIL missing history' >&2; exit 1; fi
check effect-duplicate standby; check effect-retry standby
: > "$d/pending.db-wal"
if reconcile "$d/pending.db" "$d/done.db"; then echo 'FAIL unclosed pending copy' >&2; exit 1; fi
rm "$d/pending.db-wal"
check effect-duplicate standby; check effect-retry standby
printf 'PASS unclosed copy refused\n'
for mutation in "UPDATE inbox SET payload=X'007FFE'" "UPDATE inbox SET tenant='tenant-b'" "UPDATE inbox SET endpoint='endpoint-b'" "UPDATE inbox SET provider='provider-b'" "UPDATE inbox SET event_id='evt-other'" "UPDATE inbox SET delivery_id='msg-other'" "DELETE FROM effect" "UPDATE effect SET ticket='other'" "UPDATE ticket SET revision=6" "INSERT INTO work VALUES('tenant-a','endpoint-a','provider-a','evt_17')"; do
  cp "$d/done.db" "$d/bad.db"
  db=$d/bad.db; sql "$mutation;"; db=$d/live.db
  if reconcile "$d/pending.db" "$d/bad.db"; then echo "FAIL contradictory history: $mutation" >&2; exit 1; fi
  check effect-duplicate standby; check effect-retry standby
done
cp "$d/pending.db" "$d/bad-pending.db"
db=$d/bad-pending.db; sql 'DELETE FROM work;'; db=$d/live.db
if reconcile "$d/bad-pending.db" "$d/done.db"; then echo 'FAIL missing pending work' >&2; exit 1; fi
check effect-duplicate standby; check effect-retry standby
reconcile "$d/pending.db" "$d/done.db"
check effect-duplicate duplicate
check effect-retry no-work
check effect-done effect-state:7:inbox1:work0:effect1
expect recovered-integrity 'PRAGMA integrity_check;' ok

# Separate fixed-clock policy experiment. The body and IDs are synthetic and
# already trusted; attempt freshness is independent of immutable event age.
db=$d/retention.db
sql "CREATE TABLE event(id TEXT PRIMARY KEY, delivery TEXT NOT NULL, payload BLOB NOT NULL, occurred INTEGER NOT NULL, state TEXT NOT NULL); INSERT INTO event VALUES('done','msg',X'007FFF',1000000,'done'),('pending','msg-p',X'007FFF',1000000,'pending'),('unknown','msg-u',X'007FFF',1000000,'unknown');"
# Exactly seven days is accepted by this witness; older is rejected.
for pair in '1604799:1' '1604800:1' '1604801:0' '999699:0' '999700:1' '999701:1'; do
  now=${pair%:*}; wanted=${pair#*:}
  expect "age-$now" "SELECT CASE WHEN 1000000 >= $now-604800 AND 1000000 <= $now+300 THEN 1 ELSE 0 END;" "$wanted"
done
sweep() { sql "BEGIN IMMEDIATE; DELETE FROM event WHERE state='done' AND $1 > occurred+691200; COMMIT;"; }
sweep 1691199; expect before-floor "SELECT count(*) FROM event WHERE id='done' AND delivery='msg' AND payload=X'007FFF';" 1
sweep 1691200; expect at-floor "SELECT count(*) FROM event WHERE id='done' AND delivery='msg' AND payload=X'007FFF';" 1
sweep 1691201; expect after-floor "SELECT (SELECT count(*) FROM event WHERE id='done')||':'||(SELECT count(*) FROM event WHERE id IN ('pending','unknown') AND payload=X'007FFF');" '0:2'
# Even with a fresh attempt timestamp (now), immutable occurred_at is expired.
expect fresh-attempt-expired "SELECT CASE WHEN 1000000 >= 1691201-604800 AND 1000000 <= 1691201+300 THEN 1 ELSE 0 END;" 0
sql "INSERT INTO event SELECT 'done','msg',X'007FFF',1000000,'pending' WHERE 1000000 >= 1691201-604800 AND 1000000 <= 1691201+300;"
expect no-revival "SELECT count(*) FROM event WHERE id='done';" 0
