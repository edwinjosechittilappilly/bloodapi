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
