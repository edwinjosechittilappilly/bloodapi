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
The system SHALL atomically consume one valid approval, persist its deciding supervisor, decision ID, exact action ID and reviewed resource revision, and enqueue continuation. After current authorization, an identical retry by that supervisor returns the original decision and action IDs; a conflicting decision is rejected. Neither a retry nor a concurrent submission SHALL authorize another execution.

#### Scenario: Crash before invocation
- **WHEN** the process crashes after approval consumption and continuation commit but before invocation
- **THEN** restart recovers the same recorded action and a repeated approval cannot create another action

#### Scenario: Lost approval response
- **WHEN** the supervisor's `202` response is lost and the same currently authorized supervisor retries the identical decision for the same proposal version
- **THEN** the response returns the original decision and action IDs without another execution
- **AND** a conflicting decision is rejected

### Requirement: Fence and authorize the local action write (B03)
Before the local effect the system SHALL recheck the actual deciding supervisor and requester/execution principal's current tenant and resource grants and approval validity. At the local mutation boundary it SHALL order current authorization, current worker fence and reviewed resource revision atomically with the write. Unavailable authorization, revoked grants, a superseded fence or a changed revision SHALL prevent mutation.

#### Scenario: Approver-only revocation
- **WHEN** the deciding supervisor's grant alone is revoked after approval and before the action write
- **THEN** the action is refused and the ticket remains unchanged

#### Scenario: Worker superseded after claim
- **WHEN** a worker claims an approved action but is superseded before the ticket mutation
- **THEN** that worker cannot write even if its claim was formerly valid

#### Scenario: Revocation and intervening reassignment
- **WHEN** permission is revoked before execution or the ticket revision changed after review
- **THEN** the action is refused and the reassigned ticket is not overwritten

#### Scenario: Approved action succeeds after restart
- **WHEN** an authorized supervisor approves an unchanged proposal and the worker restarts after continuation is committed
- **THEN** the recovered action succeeds and changes the reviewed ticket exactly once in the local fixture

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
