# Spec Delta

## Purpose

Deliver bounded typed progress for ephemeral support exports with explicit result validation and cancellation.

## ADDED Requirements

### Requirement: C06 authorized admission before stream

The system SHALL complete C04 authentication and tenant/resource authorization and C03/C05 readiness, quota and execution admission before committing stream headers or invoking the producer. The operation's single declaration SHALL expose `text/event-stream` in OpenAPI.

#### Scenario: Producer denied before invocation
- **WHEN** a caller is revoked, cross-tenant, over quota, or admission is unavailable
- **THEN** the appropriate HTTP error is returned before stream headers and the producer is not called.

### Requirement: C06 explicit typed stream outcome

An authorized ephemeral stream SHALL emit typed progress and exactly one validated final success event for a completed result. Partial events and EOF without final success SHALL NOT constitute success, and visible output SHALL NOT trigger silent retries.

#### Scenario: Progress and validated completion
- **WHEN** a support export is consumed through the supported proxy
- **THEN** a progress event arrives before work finishes, followed by a typed validated final success event.

#### Scenario: Invalid final value or truncated response
- **WHEN** the final value fails validation or the connection ends without a success event
- **THEN** the consumer sees no validated success and treats the result as incomplete.

### Requirement: C06 error and lifecycle boundaries

The system SHALL return an ordinary C02 HTTP problem before headers; after headers it SHALL emit a typed terminal error when possible and stop without falsely reporting success. Streams SHALL use literal Cache-Control: no-store, bounded buffering and backpressure, heartbeats, idle and total deadlines, and cancellation on disconnect.

#### Scenario: Failure on either side of headers
- **WHEN** an upstream error occurs before the response head
- **THEN** an ordinary appropriate HTTP Problem Details response is sent and no SSE event starts.

#### Scenario: Failure after output
- **WHEN** upstream fails after headers
- **THEN** a typed terminal error is sent if the connection permits, work stops and no final success or retry follows.

#### Scenario: Slow reader or disconnect
- **WHEN** a reader stalls beyond the configured buffer or disconnects abruptly
- **THEN** buffering stays bounded, work is cancelled and stopped, and its capacity is released exactly once; overflow may close without an event if the peer cannot receive one.

#### Scenario: Drain or deadline
- **WHEN** drain or a deadline interrupts an active stream
- **THEN** work stops within the qualified bound, capacity returns, and the client receives a terminal error when possible or an incomplete EOF, never a fabricated success.
