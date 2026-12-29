# Spec Delta

## Purpose

Bound per-replica ticket-import rate and concurrent work without confusing tenant quotas with service overload.

## ADDED Requirements

### Requirement: C05 authenticated local quota

The system SHALL support optional configurable edge abuse limits independently of application usage quotas. Usage quotas SHALL use authenticated human or service principal, authorized tenant, operation and server-owned tier, never caller headers. Unknown or unavailable entitlements and required quota state SHALL fail closed. The optional local adapter is single-replica only; B06b owns the separately qualified atomic shared Redis adapter.

#### Scenario: Tenant isolation and retry
- **WHEN** tenant A exhausts its import quota and tenant B invokes the same operation
- **THEN** A receives 429 Problem Details with Retry-After when a refill time is known, while B remains eligible under its own quota.

#### Scenario: Missing authority or quota failure
- **WHEN** verification, tenant authorization or limiter state is unavailable
- **THEN** protected work is not invoked and an appropriate C04 denial or 503 is returned, not an unmetered success.

### Requirement: C05 plan allowances and self usage

The example SHALL grant Free 100 and Pro 10000 export calls per calendar week, resetting Monday 00:00 UTC. Window identity SHALL be stable across tier changes and used calls SHALL remain charged after upgrade or downgrade; a downgrade below usage blocks new calls until reset. A caller SHALL be able to read its own limit, used, remaining and resets_at without consuming quota by default; peer usage SHALL NOT be disclosed.

#### Scenario: Plan change and weekly boundary
- **WHEN** a principal has used 100 calls, upgrades or downgrades during the same UTC week, and reaches the next Monday boundary
- **THEN** usage remains 100 until the reset and the new tier ceiling applies immediately; after reset the new window starts at zero.

#### Scenario: Self usage and isolation
- **WHEN** an authenticated principal requests its usage or attempts to read a peer's usage
- **THEN** its own current limit, used, remaining and resets_at are returned without default charge, and peer usage is denied or concealed.

### Requirement: C05 separate rate and capacity accounting

A usage debit SHALL occur once only after successful C01 parsing, binding and validation, C04 authorization and C03 execution reservation. Invalid, denied, exhausted or overloaded requests SHALL NOT debit usage, while later execution failures SHALL debit it; independent edge abuse controls MAY count invalid requests. Quota exhaustion SHALL return a correlated stable C05 429 Problem Details preserving Retry-After when the reset is known.

#### Scenario: Debit boundaries
- **WHEN** parsing, authorization or capacity admission fails, or a successfully admitted handler later fails
- **THEN** the rejected request costs no usage, and the admitted request costs exactly one call.

### Requirement: C05 capacity accounting

Concurrent completed-body work SHALL be bounded separately from rate. Saturation or unready admission SHALL return 503 without charging usage. Owned capacity SHALL be released exactly once only after work stops.

#### Scenario: Saturation and release
- **WHEN** all work slots are held and another eligible request arrives
- **THEN** it receives 503 without invoking work or consuming quota, and a subsequent request can enter after the original work stops.

#### Scenario: Drain and cancellation
- **WHEN** drain begins or admitted work fails, is cancelled, or disconnects
- **THEN** no new work enters during drain and each acquired slot returns once after its owner has stopped; no incomplete body reserves a work slot.
