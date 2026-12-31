# Durable run storage: provisional reference decision

## Decision and boundary

For the first **experimental reference**, choose a single SQLite database on a private, durable local filesystem, owned by one host, with one application process and a bounded writer/worker arrangement. Keep the run, scoped idempotency record, outstanding-capacity reservations, checkpoint, events and runnable outbox in the **same database and transaction**. Do not use a separate in-memory queue as the source of truth. This is a proposed topology, **not a supported persistent profile or a release claim**. The native `sqlite3` proof below does not qualify Blood's `bsqlite`, a BloodAPI adapter, or host crash durability. The decision targets B02 and B06 and the support-triage run/restart use case in [SPEC](../SPEC.md); the governing [durable-runs delta](../openspec/changes/durable-runs/specs/durable-runs/spec.md) also requires authorization, scoped recovery, capacity and lifecycle semantics that this experiment does not implement.

The topology deliberately excludes multi-host access, network filesystems, separate attached databases, and distributed failover. SQLite WAL permits one writer at a time, requires all participating processes on the same host, and does not make transactions across attached databases atomic as a set ([SQLite WAL](https://www.sqlite.org/wal.html)). `BEGIN IMMEDIATE` obtains the write transaction up front and may return `SQLITE_BUSY`; bounded contention handling must fail admission rather than claim acceptance ([transactions](https://www.sqlite.org/lang_transaction.html)). A successful SQLite commit is not a substitute for testing actual storage and power-loss behavior. Use WAL with `synchronous=FULL` on every writer, verify the selected mode and required filesystem behavior, and account for the WAL and checkpoints in operations; `NORMAL` can lose recent commits on power loss ([WAL durability](https://www.sqlite.org/wal.html#performance_considerations)). SQLite reports a WAL-reset corruption bug in 3.7.0–3.51.2, fixed in 3.51.3 and specific backports; actual embedded engine versions and fixes must be qualified, not inferred from the native CLI ([SQLite advisory](https://www.sqlite.org/wal.html#the_wal_reset_bug)).

## Comparison with pinned Blood v0.0.25

The pinned Blood commit is [`427981f4d5a53da52eaa1f70b75170bd23c2de46`](https://github.com/anomalyco/blood/tree/427981f4d5a53da52eaa1f70b75170bd23c2de46), the v0.0.25 commit recorded in this repository's [lockfile](../package.lock).

| Candidate | Evidence and implications | Decision |
| --- | --- | --- |
| Native SQLite / Blood `pkg/bsqlite` | The official [pinned bsqlite README](https://github.com/anomalyco/blood/blob/427981f4d5a53da52eaa1f70b75170bd23c2de46/pkg/bsqlite/README.md) describes a pure-Blood SQLite-format engine, explicit transactions, constraints, bound parameters and WAL. Writer admission and file-lock interoperability have specific restrictions; foreign keys default off per connection; set the SQL clock explicitly before time-dependent statements. A failed publish has an ambiguous outcome: close, reopen and resolve by scoped key. `RETURNING` is not itself commit acknowledgment. | Lowest operational footprint for a local reference; qualify the actual pinned engine, bindings, filesystem and failure behavior separately. Native SQLite evidence cannot establish bsqlite compatibility or exact SQL support. |
| PostgreSQL / Blood `pkg/pg` | PostgreSQL offers transactions, uniqueness and row locks for a future shared server. [Read committed](https://www.postgresql.org/docs/18/transaction-iso.html) takes a new snapshot per command, so snapshot/watermark recovery needs one consistent snapshot or explicit synchronization. Serializable transactions can abort and require whole-transaction retry. The [pinned pg README](https://github.com/anomalyco/blood/blob/427981f4d5a53da52eaa1f70b75170bd23c2de46/pkg/pg/README.md) describes scoped transactions, but warns its TLS and cryptography are early pre-alpha, unaudited and not for production; SCRAM uses that crypto even without TLS. | Do not select as a supported network backend; extra server and client-security qualification make it a later candidate, not a shortcut to multi-host support. |

## Required transaction protocol before implementation

1. Reauthorize before lookup or replay, with tenant, principal and operation in the unique key. Inside a write transaction resolve the unexpired key, compare the **normalized** input identity and return the existing run only for an identical request. Reject changed input; expiry is an explicitly defined new request. Concurrent admission must reserve both tenant and system capacity, then insert the key, run, checkpoint and outbox atomically. No `202` until commit succeeds; storage or capacity failure is not acceptance.
2. After an ambiguous commit result, reconnect and resolve the key under current authorization rather than blindly creating another run. Keep key retention independent from events and runs; enforce a documented expiration policy. A collision-resistant normalized identity and its versioning are an implementation decision, not demonstrated by the literal test values.
3. Claim or supersede an owner transactionally by incrementing a persistent fence. Every checkpoint, event, terminal result and action claim must be conditional on the current fence, with zero affected rows treated as stale. Lease expiry must also be checked using a qualified time source; a fence alone does not revoke an expired but not yet superseded owner. Serialize cancellation against action claims; reauthorize each deferred ticket read.
4. Read a recovery snapshot and watermark from the same consistent boundary, replay strictly after it, and detect retention overtaking the watermark. Document retention/deletion, WAL checkpoint management, operational limits, backup and restore. Use a consistent backup mechanism rather than copying a live main file alone: the [WAL is part of persistent state](https://www.sqlite.org/wal.html#the_wal_file), and SQLite provides an [online backup API](https://www.sqlite.org/backup.html). Restore must reconcile ambiguous external effects before dispatch resumes.

## Scoped native evidence

Run from the repository root with the `sqlite3` CLI and POSIX shell; no credentials or network service are used:

```sh
sh research/durable-run-storage-proof.sh
```

The script creates a private disposable database, two independent concurrent admission processes and deterministic sample tenant `t`, caller `c`, operation `route`, key `k`, input `input-a`; it removes only its own temporary directory on exit. Observed locally with native SQLite 3.54.0:

```text
PASS wal-mode: wal
PASS rollback: 00
PASS concurrent-admission: 1:1:1
PASS lost-response-replay: candidate-a
PASS changed-input-conflict: conflict
PASS stale-worker: 0
PASS current-worker: 1
PASS final-checkpoint: 2:fresh
```

The race winner may instead be `candidate-b`. Rollback shows neither inserted run nor outbox remains; the race leaves one run, one key and one work row. The lost response is **simulated by discarding the committed result and opening a new CLI connection**, not by killing a server during commit. The changed-input check classifies a mismatch; it does not implement HTTP `409`. Fence 1's conditional update affects zero rows after fence 2 commits, while fence 2 changes the checkpoint. A missing CLI, SQL/lock error, failed assertion or timeout produces a nonzero exit rather than a pass; a busy concurrent writer waits up to five seconds in this experiment.

This native proof does **not** demonstrate a process crash, power failure, actual commit-acknowledgment loss, bsqlite interoperability, expired lease rejection, key expiry, authorization, capacity, event recovery, external effect handling, migrations, backup/restore or production durability.
 
## Scoped Blood `bsqlite` evidence

The standalone [consumer and runner](../examples/support-triage/compat/durable-store/) use the official short package name. Blood's `pkg add bsqlite` automatically pins it to the compiler release; specifying `--tag` with that name is rejected. The fixture lock records v0.0.25, commit `427981f4d5a53da52eaa1f70b75170bd23c2de46`, and its package hash. With Blood 0.0.25 and the native `sqlite3` CLI on `PATH`, run:

```sh
cd examples/support-triage/compat/durable-store
/path/to/blood pkg fetch
BLOOD=/path/to/blood sh proof.sh
```

The consumer executes SQL through `bsqlite.execute_script_stdio`, opening a local database anew for each command. Sample input is key `k1`, input `input-a`, run `r1`, and fence values 1 then 2. On macOS arm64 with the pinned compiler and native SQLite 3.54.0, the observed output after the build was:

```text
PASS reopen: 1:1:1:r1
PASS rollback: 00
PASS unique-key: 1
PASS stale-fence: 0
PASS current-fence: 1
PASS final-reopen: 2:fresh
PASS native SQLite reopen: 2:fresh
```

The duplicate insertion was rejected with `bsqlite: constraint failed` and a nonzero status; the script fails if that expected error is absent, if a SQL statement or assertion fails, if the compiler version is not 0.0.25, or if native SQLite cannot reopen the database. The runner builds in and removes its own private temporary directory. It tests one committed run/key/outbox transaction, a separate explicit rollback, scoped-to-this-sample uniqueness, short process reopen, and a superseded fence's zero affected rows. Native SQLite reads the closed Blood-written file in a separate process. This does not test WAL, concurrent bsqlite writers, process crashes, lost commit acknowledgments, real lease expiry or any BloodAPI integration; in particular, it is not B02 qualification.

Qualification still needs Blood-level concurrent and fault-injected tests, worker termination/restart, bounded busy/failure handling, event/watermark and retention races, security review, migration/deletion/restore drills, and the supported core and backend matrix required by SPEC. Until then, no persistent runtime capability is advertised.

## B02 storage decision proposal: pinned Blood WAL

For review, select **pure-Blood `bsqlite` 0.1.0 from Blood v0.0.25**, commit `427981f4d5a53da52eaa1f70b75170bd23c2de46`, lock hash `blake3:0b4426d11974e886ac3b12c4ab2630d7d8eae745d23aa20ae221bdec1ef13e7a`, not the system SQLite CLI as a production binding. This is a proposed experimental backend, not a qualification or approval. The target investigated here is macOS arm64, one host, private local durable filesystem, one database and one application process; multiple worker processes are a qualification target, not yet a supported topology. No network filesystem, cross-host writer, attached database or external queue is included. Native SQLite is a separate engine and an oracle only; a sequential read of a closed file does not establish concurrent engine interoperability. The pinned Blood package's separate `sql.sqlite` typed layer wraps this engine and introduces another surface to qualify; it is not needed for this initial choice. The pinned `pkg/pg` remains a future server candidate, not a qualified alternative, given the client security warning above. No assumption about SQL capabilities or operational guarantees of a different Blood release transfers to this pin.

The pinned engine's documented POSIX WAL locks permit multiple writer connections but **serialize write transactions**, returning a nonblocking lock error on contention; it does not promise two simultaneous write transactions. Rollback-journal writers instead hold an exclusive lease. The Windows behavior described upstream is different and is outside this experiment. Each connection must enable and verify foreign keys outside a transaction, verify WAL and `synchronous=FULL`, set `fullfsync=ON` for the proposed macOS durability envelope, and use a qualified wall clock for each time-dependent statement; the library's default SQL clock is stopped. Use bound parameters and a random SipHash key for untrusted input. The upstream documentation describes `F_FULLFSYNC` on macOS with this setting, but the observed fixture does not prove physical power-loss durability. Protect the directory and sidecars with private permissions; never rename or unlink an active database. Monitor WAL size and checkpoint progress: the pinned engine caps a WAL generation at 262,144 frames, and blocked readers can prevent reuse. A full checkpoint must not be mistaken for a backup or attempted as an unbounded foreground retry. Disk full, corruption, busy, failed sync, and uncertain publication fail admission; after an uncertain publication close and reopen before resolving the authorized key.

### Independent Blood process observation

With the existing fetched lock, from `examples/support-triage/compat/durable-store`:

```sh
BLOOD=blood sh concurrency.sh
```

On macOS arm64 using the pinned Blood executable, one run returned writer statuses `0 1`, the second writer reporting `bsqlite: database is locked`; the first committed. A subsequent run returned `0 0`, with the second transaction serialized after the first. In both, a fresh Blood process read one run, one scoped key and one outbox row; the latter run replayed the winning key as `a`. Fresh processes then advanced fence 1 to 2, observed stale update count 0, current update count 1, and reopened `2:fresh`. Both contenders are independent Blood processes released via FIFOs against one disposable WAL database; one performs a longer transaction to expose contention. The second experiment demonstrates that two processes can each complete a transaction over the same file and preserve one row in this particular race, not that their write transactions overlap. The first demonstrates an actual busy outcome; the experiment does not implement a retry policy or turn busy into acceptance. The replay read is a later fresh process, not a second HTTP acceptance. The fence is a conditional checkpoint update, not a real lease or every required fenced operation. Reopening a committed file is not worker kill/restart, a crash, commit-ack loss, authorization, capacity accounting, power failure, or proof of all concurrency schedules. Consequently the full B02 two-worker/restart/single-acceptance/fencing requirement remains **unproven** on the pinned platform. The earlier native SQLite and sequential Blood observations remain independently scoped above.

### Inbox and restore witness

From the same fixture directory, run `BLOOD=blood sh restore-witness.sh` with the pinned compiler and fetched lock. On macOS arm64, the Blood `bsqlite` consumer reopened its disposable SQLite file for each operation. Rollback left inbox and outbox counts at `0:0`. Retry committed one normalized synthetic event and its matching outbox row. Discarding the acknowledgment and retrying left the same pair at `1:1`, and the unique inbox constraint rejected a duplicate.

The script also restores an older WAL database backup taken before a claim and an approval revocation. It checks that the closed database has no WAL, shared-memory, or rollback sidecar before copying or replacing it. With dispatch stopped, it copies the revocation and the new generation from a separate disposable SQLite authority into the restored file. It reissues the same numeric fence under the new generation, so only the generation can reject an old claim with an active approval. The old claim and a current claim with a revoked approval each changed zero ticket rows; a current claim with an active approval changed one.

This rehearsal does not prove HTTP or crash recovery, concurrent restore, hardware durability, or atomic reconciliation between databases. Keep dispatch disabled after a real restore unless the surviving authority and its reconciliation can be verified.

### Native bound lease witness

Run `BLOOD=blood sh lease-witness.sh` from the same directory. The macOS arm64 run used `Database.open_rw`, typed bound arguments, and a prepared statement with checked step and finish. The writer enabled and read back WAL, foreign keys, `synchronous=FULL`, and `fullfsync=ON`. With a fixed clock sample at the expiry instant, the guarded write changed zero rows and left `007fff` intact. A current claim updated one row, and `0900ff` survived close and reopen.

The fixed clock samples do not qualify a real clock or show what happens if a process pauses between predicate evaluation and durable commit. Reading back the flush settings does not prove the hardware honors them.

### Two-process live-clock lease witness

With the fetched lock and Blood 0.0.25, run `BLOOD=blood bash live-clock-witness.sh` from `examples/support-triage/compat/durable-store`. The witness passed on macOS arm64. Two independent Blood processes synchronize through bounded barriers. The owner commits generation 1/fence 7 with a two-second deadline and closes its database before waiting outside any transaction. The supervisor sends SIGSTOP and confirms the stop before the observer checks that its live sample falls between issuance and expiry. The observer sleeps for the remaining interval and re-samples the live clock; the sample, not the sleep, establishes expiry. The supervisor resumes the owner. The owner opens a write transaction, confirms the original generation, fence and value still match, and takes a fresh clock sample. Its expiry-guarded update changes **0** rows. The observer then issues fence 8, commits a current guarded update, and reopens `1:8:current`. Both processes must succeed; the supervisor bounds barriers and exits, and resumes, terminates, and reaps still-owned children on failure.

The pinned [clock implementation](https://github.com/anomalyco/blood/blob/427981f4d5a53da52eaa1f70b75170bd23c2de46/std/sys.blood) routes `Clock.Live.now` to `std.rt.monotonic_ns`; the [native runtime](https://github.com/anomalyco/blood/blob/427981f4d5a53da52eaa1f70b75170bd23c2de46/std/rt/sys.blood) uses `CLOCK_UPTIME_RAW` on macOS and `CLOCK_MONOTONIC` on Linux. This run observes compatible samples from these processes on this host and boot, not a portable or cross-boot clock guarantee. It does not prove safety if a process pauses between sampling/evaluating the predicate and durable commit, nor crash, corruption, power-loss, multi-host or production durability; the two-second deadline is experimental rather than an operational lease policy.

### Migration and retention witness

With the fetched lock and Blood 0.0.25 on `PATH`, `sh migration-retention.sh` from `examples/support-triage/compat/durable-store` passed on macOS arm64 in **4.73 seconds real**, including both builds. In disposable rollback-journal databases, a constraint failure after transactional DDL left version 1 and its data intact and writable after reopen; a previously closed copy upgraded to version 2. A fixture startup guard allowed a version-2 write but refused a genuinely newer version-3 shape before opening a writer; the closed file compared byte-for-byte unchanged. Reopened connections enabled foreign keys, rejected an orphan and reported `integrity_check` as `ok` and no `foreign_key_check` rows. At the synthetic time 100, a forced retention failure rolled back an earlier deletion; a fixture ACL denied an unauthorized actor, while the authorized transaction deleted two eligible terminal records, including a key expiring exactly at 100. An unexpired key, pending approval, unknown effect, active run and other-tenant run remained after reopen; integrity and foreign-key checks remained clean. This is a sample version scheme, authorization table and retention policy, not a production migration, authorization system, backup method for a live WAL, crash/power-loss test, concurrent version-check protocol or retention-policy approval. It does not qualify the B02 runtime backend or establish asynchronous HTTP support; those decisions remain gated.

### Proposed schema and transaction boundaries

A versioned schema in this **one** database should have the following logical keys and constraints; the actual DDL and supported SQL must be proven against the pinned binding, not inferred from SQLite CLI behavior.

- `runs`: primary key `(tenant_id, run_id)`; requester, operation, lifecycle state, monotonic fence, lease owner and expiry, cancellation flag, checkpoint and terminal result references, revision and timestamps. Only a committed claim increments the fence. Never recycle a run ID or fence.
- `idempotency`: primary key `(tenant_id, caller_id, operation_id, key)`; normalized-input identity and normalization version, run reference and expiry. Current authorization precedes lookup; an unexpired matching key returns its run and a mismatch conflicts. Expiry replacement is serialized with admission. The chosen normalization and collision-resistant identity mechanism require separate security review.
- `capacity`: a system row and tenant rows with bounded outstanding counts; update both in the admission transaction and decrement exactly once at terminal transition, including approval waits in outstanding counts. Persist an idempotent release marker on the run, and reconcile counters from nonterminal runs during a stopped-dispatch maintenance procedure.
- `work_outbox`: unique work ID and unique logical continuation `(tenant_id, run_id, continuation_revision)`; pending/claimed/completed state and claim fence. Admission commits the key, run, both reservations and initial work together. Acknowledging or retrying delivery does not replace durable work with an in-memory queue.
- `events`: primary key `(tenant_id, run_id, sequence)` with monotonically increasing per-run sequence and payload; the run records the latest sequence and lowest retained sequence. Snapshot and watermark come from the same read transaction. A cursor behind the retained floor signals reset, including if retention overtakes replay; tenant and current authorization are checked independently of the cursor.
- `actions` and `approvals`: action ID, exact normalized action and reviewed resource revision, requester, outcome including unknown, and action claim/fence; approval ID, authorized approver, expiry and one-time consumption state. Approval consumption, action record and continuation enqueue commit together, and the downstream mutation must check the reviewed revision atomically. A fence or database transaction alone cannot make an external side effect exactly once.
- `webhook_inbox` and `delivery_outbox`: independently scoped unique provider/delivery identifiers, payload identity, retention deadline and durable work/attempt state. Verify inbound bytes before the atomic dedupe-plus-work commit; outbound delivery is at least once. This is a reservation of transactional boundaries for B04, not a webhook implementation or security claim.

Claims, cancellation and terminal transitions must serialize with action claims. Every checkpoint, event, result and action claim checks the current fence **and unexpired lease**, using a qualified clock; zero affected rows is rejection. Authorization is rechecked for deferred ticket reads. A stale worker cannot be made safe merely by checking a fence before an external operation: the downstream system must enforce its own idempotency/revision condition or the result must be recorded as unknown and reconciled.

### Migration, retention, backup and restore proposal

Use an explicit integer schema version and ordered, transactional forward migrations, with startup refusing unknown newer versions. Quiesce admission and workers for migrations until online compatibility is separately proven; back up and rehearse upgrade and restore on a disposable copy before deployment. Backward application binaries must not write a newer schema; rollback means a tested compatible reverse migration or restoring a pre-migration backup with the associated data-loss/reconciliation procedure, not blindly downgrading the version. Verify constraints, indexes, foreign keys and integrity after migration and restore. The pinned writer's full admission validates more than its documented `integrity_check`; qualify both and required SQL before depending on either.

Proposed configurable defaults for review, not current runtime behavior: key window **24 hours** from acceptance; terminal runs and checkpoints **30 days**; events **7 days**, bounded additionally by a per-run cap; webhook inbox dedupe and delivery records **30 days**; approvals/action audit **90 days**. Run deletion cannot cascade-delete an unexpired key or unresolved external action: retain the minimal authorized key-to-run tombstone until its key expires, and retain unresolved actions until reconciliation and applicable policy permit deletion. Expiry is not an authorization bypass. Deletion is scoped, transactional, audited without sensitive payloads, and must honor legal/privacy requirements; configuration must reject incompatible windows. These numbers and privacy policy require owner approval.

For the proposed local profile, accepted-work recovery point is the last successfully flushed commit under the stated filesystem and hardware assumptions; a machine or disk loss after the latest backup can lose all later accepted work. A backup schedule and actual measured RPO/RTO require an operator decision, and this experiment demonstrates neither. Use a qualified consistent SQLite online backup mechanism or stop all writers and readers, close the database and copy the complete consistent state; never copy only the live main file while WAL may contain committed frames. Since availability of the online backup API through this Blood binding is unproven, quiesced offline backup is the initial proposal. Protect and verify backups, retain their schema/version metadata and rehearse restoring to a separate private location.

Before restored dispatch starts, keep admission and execution disabled, validate the restored database and version, rebuild reservations and identify work that may have executed after the backup. Rotate/reissue ownership using a non-reused restore generation or fence high-water mark maintained outside the restored database and surviving the restore; advancing only the restored fence can reuse a value already issued after the backup. Every claim and protected write must enforce the resulting generation or fence, including at any downstream boundary that accepts claims. If that independent state cannot be established, dispatch remains disabled. Qualification must restore an older backup after issuing a later claim, reissue ownership, and prove that the old claim cannot write while the new claim can. Reconcile every possibly executed external action using a downstream stable idempotency key and authoritative status, or mark it unknown for authorized manual reconciliation; do not blindly replay an ambiguous effect. A restore to a point before an acceptance may erase its idempotency key, so a retry can duplicate an external effect unless an independent downstream deduplication/reconciliation record survives the restore. This is an explicit recovery limitation, not exactly-once delivery. Qualifying fault injection, expired leases, complete fence coverage, snapshot/retention races, crash and restore drills, deletion, migrations, operational bounds, security and review remain prerequisites to approval and any supported-profile claim.
