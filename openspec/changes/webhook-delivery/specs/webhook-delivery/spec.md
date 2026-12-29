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
The system SHALL atomically commit the completion event and outbox record, sign via a vetted integration, and deliver only to approved HTTPS destinations after actual-connection and redirect policy checks on every attempt, including replay.

#### Scenario: Retried notification
- **WHEN** the receiver first returns 5xx and then accepts the retried `triage.completed`
- **THEN** the same delivery ID is used and a deduplicating receiver performs one state change.

### Requirement: B04 observable replay and consumer deduplication
The system SHALL expose bounded attempts, distinct attempt IDs, replay status and outcome, delivery ID, terminal failure and authorized time-bounded replay. Retries and replay SHALL retain event, delivery and consumer identity. The consumer SHALL atomically deduplicate the stable identity with its effect, scoped to tenant and consumer.

#### Scenario: Exhaustion and replay
- **WHEN** the receiver remains unavailable through the retry budget
- **THEN** the delivery is marked undelivered and only an authorized replay inside the documented retention window can schedule another policy-checked attempt, with its attempt status and outcome observable.

#### Scenario: Replay an already accepted event
- **WHEN** an authorized operator replays an event already accepted by its consumer within the replay window
- **THEN** the replay reaches the same consumer with unchanged event and delivery identity, its distinct attempt and outcome are observable, and the consumer's atomic dedupe prevents a second state change.

#### Scenario: Disallowed destination
- **WHEN** the actual destination or a redirect violates egress policy
- **THEN** no request reaches it and the attempt is recorded as denied.

### Requirement: B04 retention through the last attempt
The consumer SHALL retain deduplication keys through the last permitted arrival, including a replay queued before the scheduling cutoff. After retention expires, the consumer SHALL reject expired deliveries before any effect.

#### Scenario: Replay crosses the scheduling cutoff
- **WHEN** an authorized replay is queued within the scheduling window and delivered after that window closes
- **THEN** the receiver still deduplicates the accepted event or rejects the expired delivery before any second effect.
