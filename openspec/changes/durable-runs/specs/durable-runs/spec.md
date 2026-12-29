# Durable Runs Delta

## Purpose

Let authorized applications run bounded work durably and recover its observable state without requiring a model provider.

## ADDED Requirements

### Requirement: Atomically accept scoped idempotent runs (B02)
The system SHALL authenticate and authorize before acceptance or replay. It SHALL namespace idempotency by tenant, authorized caller and operation and atomically persist the key, normalized input identity, run and runnable work with capacity reservation before `202` and a run ID. Within the documented key window identical input returns the original run after current authorization; changed input returns `409` Problem Details. After expiry reuse is a new request.

#### Scenario: Simultaneous same-key starts
- **WHEN** an authorized support agent concurrently starts identical ticket-routing inputs under one key
- **THEN** both accepted responses identify one run and only one runnable work item is committed

#### Scenario: Changed input and revoked access
- **WHEN** the agent repeats the key with different ticket input or loses authorization before replay
- **THEN** changed input returns `409` and revoked access is refused without revealing the prior run or starting work

#### Scenario: Admission or storage failure
- **WHEN** tenant or system outstanding capacity is exhausted or the durable transaction cannot commit
- **THEN** no accepted run or orphan runnable item is created and the request receives a documented failure
- **AND** the outstanding capacity includes queued, running and approval-waiting runs

### Requirement: Recover and fence run ownership (B02)
Runs SHALL persist resumable checkpoints and a monotonic ownership fence. Superseded workers SHALL NOT commit a checkpoint, event, terminal result or action claim. Lifecycle SHALL expose `queued`, `running`, `succeeded`, `failed`, and acknowledged `cancelled`, and support `waiting_for_approval` for B03. Cancellation SHALL be ordered against persisted execution claims and SHALL NOT imply rollback.

#### Scenario: Restart and stale worker
- **WHEN** a worker dies after a committed checkpoint and another worker claims the run while the old worker later resumes
- **THEN** the new owner resumes from committed state and the stale owner's writes are rejected

#### Scenario: Cancel races a claim
- **WHEN** cancellation commits before the action claim
- **THEN** the action is not started and the run becomes cancelled when acknowledged
- **AND** a claim committed first may finish and its outcome is recorded

### Requirement: Authorize run resources and retention (B02)
Status, result, cancel and events SHALL check current tenant and resource permission on each request, including reconnect; unauthorized cross-tenant access SHALL not reveal existence. The system SHALL document retention and deletion for keys, runs, checkpoints and events independently, plus recovery, migration and restore. It SHALL NOT claim a supported persistent profile without a qualified backend.

#### Scenario: Revoke run access
- **WHEN** an otherwise valid principal loses permission or attempts access to another tenant's run
- **THEN** status, result, cancellation and event access are refused without disclosing the run

### Requirement: Authorize deferred ticket reads (B02)
Before every deferred ticket repository read during execution or resumption, the worker SHALL recheck the original requester's current grant and tenant and routing-resource scope. Revoked access or unavailable authorization SHALL fail closed before the repository read.

#### Scenario: Grant revoked or unavailable after admission
- **WHEN** the request was accepted but the requester's grant is revoked or its authorization source becomes unavailable before the worker reads the ticket, including after restart
- **THEN** the worker refuses the read and exposes no ticket data or routing result

### Requirement: Recover bounded scoped events (B02)
The event log SHALL be bounded and ordered per run. Cursors SHALL be scoped to run and tenant and SHALL NOT grant authorization. A retained cursor replays strictly after its position. An expired cursor returns an authorized snapshot and watermark from one consistency boundary, followed by replay strictly after that watermark. Retention and expiry SHALL be documented. Disconnect SHALL NOT cancel durable work, unlike ephemeral C06 disconnect.

#### Scenario: Event races recovery
- **WHEN** a retained cursor has expired and an event commits while the client obtains its snapshot and watermark
- **THEN** the event appears in the snapshot or in replay after the watermark without omission or duplicate application

#### Scenario: Retention overtakes a recovery watermark
- **WHEN** retention removes events after the returned snapshot watermark before or during replay
- **THEN** the server explicitly signals a reset, does not silently skip the gap, and requires a fresh authorized snapshot and watermark before replay resumes

#### Scenario: Reconnect after disconnect
- **WHEN** the dashboard disconnects then reconnects with a retained authorized cursor
- **THEN** the run continues and only later retained events are delivered

#### Scenario: Foreign cursor
- **WHEN** a caller presents another tenant's cursor or lacks current resource access
- **THEN** the request is refused without exposing events or resource existence

### Requirement: Keep app execution independent of external runners (B02)
Basic application runs SHALL operate without a model provider or outbound delegation. A remote runner or delegated service SHALL require a separate explicitly enabled vetted profile; it SHALL NOT be implied by starting a run.

#### Scenario: Provider-free support routing
- **WHEN** the configured local deterministic routing operation is started without a model or remote runner
- **THEN** it can complete with a typed result and no outbound provider call
