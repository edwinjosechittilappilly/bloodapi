# Tool Approvals Delta

## Purpose

Allow a human to review and authorize one exact, typed, tenant-scoped proposed action before an app may perform it.

## ADDED Requirements

### Requirement: Register and constrain action proposals (B03)
The system SHALL accept proposals only for explicitly registered typed functions with validated arguments, versioned schemas and explicit policy. Identity, tenant and credentials SHALL be injected server-side. Unknown functions, arbitrary shell/browser/network use and caller-supplied authority SHALL NOT be executed. Runtime SHALL enforce wall-time and tool-call budgets, plus model/token budgets where configured. Model output is untrusted proposal data, not authority.

#### Scenario: Invalid or unregistered tool
- **WHEN** a proposal names an unregistered tool or violates its argument schema
- **THEN** it is refused and no tool is invoked

### Requirement: Bind review to immutable exact proposal (B03)
The system SHALL persist normalized action and arguments, stable proposal/action ID, action and tool version, run and tenant, requester, authorized approver or authority, reviewed resource revision and expiry. A reviewer SHALL see these fields and have current tenant/resource permission. Changes SHALL create a new proposal version and invalidate prior approval. Waiting proposals SHALL survive restart. Denial and expiry SHALL fail the run with distinct public reasons and no invocation.

#### Scenario: Review survives restart
- **WHEN** a support queue-change proposal is persisted and the worker restarts before review
- **THEN** an authorized supervisor sees the same action, arguments and reviewed ticket revision and the ticket remains unchanged

#### Scenario: Reject unauthorized or stale review
- **WHEN** a reviewer is unauthorized, the approval is expired, the action/version changed, or the request names a different proposal
- **THEN** the decision is refused and no action is invoked or ticket changed

#### Scenario: Deny or expire
- **WHEN** an authorized supervisor denies a pending action or its approval expires
- **THEN** the waiting run fails with the distinct applicable reason and no action is invoked

### Requirement: Atomically consume and reauthorize before execution (B03)
The system SHALL atomically consume one valid approval, persist the exact action ID and reviewed resource revision, and enqueue continuation. A repeated or concurrent approval SHALL NOT authorize another execution. Immediately before effect it SHALL recheck current requester/execution and resource permission, approval validity and cancellation ordering. The write SHALL atomically compare the resource revision against the reviewed revision and SHALL refuse an intervening change.

#### Scenario: Crash before invocation
- **WHEN** the process crashes after approval consumption and continuation commit but before invocation
- **THEN** restart recovers the same recorded action and a repeated approval cannot create another action

#### Scenario: Revocation and intervening reassignment
- **WHEN** permission is revoked before execution or the ticket revision changed after review
- **THEN** the action is refused and the reassigned ticket is not overwritten

#### Scenario: Cancellation wins
- **WHEN** cancellation commits before the execution claim
- **THEN** no action begins; if the claim committed first its outcome remains recorded even if cancellation follows

### Requirement: Preserve ambiguous action outcomes (B03)
A side effect SHALL be retried only with downstream deduplication using the stable action identity or verified non-execution. Otherwise an ambiguous outcome SHALL be recorded as unknown and require authorized reconciliation. Action reconciliation MAY update the action record without rewriting a terminal run. The system SHALL NOT promise exactly-once effects or rollback.

#### Scenario: Crash after external commit
- **WHEN** the downstream write may have committed but acknowledgement was lost and neither deduplication nor verified non-execution is available
- **THEN** the action is marked unknown and is not blindly retried; an authorized operator can reconcile its outcome

### Requirement: Separate remote delegation from local actions (B03)
The local typed action workflow SHALL NOT require a model provider or remote runner. Outbound runners or delegated services SHALL require a separately vetted and explicitly enabled profile with scoped credentials and compatible authorization, revision and recovery boundaries.

#### Scenario: No external provider configured
- **WHEN** a deterministic local queue proposal is reviewed and the supported local action is authorized
- **THEN** it can complete without a provider or delegated runner
