# Spec Delta

## Purpose

Bound per-replica ticket-import rate and concurrent work without confusing tenant quotas with service overload.

## ADDED Requirements

### Requirement: C05 authenticated local quota

The system SHALL apply configured request quotas by authenticated principal, authorized tenant and stable operation as configured, locally per replica. It SHALL fail closed when identity, authorization or quota state is unavailable, and SHALL NOT infer authority from caller-provided tenant headers.

#### Scenario: Tenant isolation and retry
- **WHEN** tenant A exhausts its import quota and tenant B invokes the same operation
- **THEN** A receives 429 Problem Details with Retry-After when a refill time is known, while B remains eligible under its own quota.

#### Scenario: Missing authority or quota failure
- **WHEN** verification, tenant authorization or limiter state is unavailable
- **THEN** protected work is not invoked and an appropriate C04 denial or 503 is returned, not an unmetered success.

### Requirement: C05 separate rate and capacity accounting

The system SHALL bound concurrent completed-body work separately from rate; rejected quota attempts SHALL NOT debit a token, admitted attempts SHALL debit once even if their handler fails, and owned capacity SHALL be released exactly once only after work stops. Saturation or unready admission SHALL return 503 without charging quota. Local quotas SHALL NOT be advertised as aggregate quotas.

#### Scenario: Saturation and release
- **WHEN** all work slots are held and another eligible request arrives
- **THEN** it receives 503 without invoking work or consuming quota, and a subsequent request can enter after the original work stops.

#### Scenario: Drain and cancellation
- **WHEN** drain begins or admitted work fails, is cancelled, or disconnects
- **THEN** no new work enters during drain and each acquired slot returns once after its owner has stopped; no incomplete body reserves a work slot.
