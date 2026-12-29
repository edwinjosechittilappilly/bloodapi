# Spec Delta

## Purpose

Allow scoped external events to enter durably and asynchronous support results to reach approved consumers with bounded at-least-once delivery.

## ADDED Requirements

### Requirement: B04 verified durable intake
The system SHALL validate bounded raw input, provider signature and timestamp where supported and typed event before atomically committing tenant/provider-scoped deduplication and durable inbox work or the resulting state change. It SHALL return 2xx only after that commit, and reject conflicting IDs without applying work.

#### Scenario: Commit and duplicate
- **WHEN** a valid `ticket.updated` is committed and then redelivered within the documented dedupe window
- **THEN** each delivery may receive 2xx but only one durable work item or state change exists.

#### Scenario: Rejected or interrupted intake
- **WHEN** verification or validation fails, storage fails, or a crash occurs before commit
- **THEN** no 2xx is acknowledged and no partial dedupe suppresses a later valid retry.

### Requirement: B04 transactional controlled delivery
The system SHALL atomically commit the completion event and outbox record, sign via a vetted integration, and deliver only to approved HTTPS destinations after actual-connection and redirect policy checks on every attempt, including replay. It SHALL expose bounded attempts, delivery ID, terminal failure and authorized time-bounded replay; retries and replay SHALL retain delivery identity.

#### Scenario: Retried notification
- **WHEN** the receiver first returns 5xx and then accepts the retried `triage.completed`
- **THEN** the same delivery ID is used and a deduplicating receiver performs one state change.

#### Scenario: Exhaustion and replay
- **WHEN** the receiver remains unavailable through the retry budget
- **THEN** the delivery is marked undelivered and only an authorized replay inside the documented retention window can schedule another policy-checked attempt.

#### Scenario: Disallowed destination
- **WHEN** the actual destination or a redirect violates egress policy
- **THEN** no request reaches it and the attempt is recorded as denied.
