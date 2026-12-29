# Spec Delta

## Purpose

Enforce one aggregate support-import quota consistently across service replicas and reject protected work when the quota backend is unavailable.

## ADDED Requirements

### Requirement: B06 atomic shared quota
The shared limiter SHALL atomically check and debit the configured tenant, principal and route quota across replicas; a definite exceeded quota SHALL return 429 and Retry-After when known.

#### Scenario: Two-replica contention
- **WHEN** simultaneous requests reach two replicas sharing one quota
- **THEN** their total admitted work does not exceed the configured cap and another tenant's quota remains independent.

### Requirement: B06 fail closed on backend failure
Protected metered work SHALL fail with 503 and not execute when the shared backend is unavailable or the debit outcome is uncertain; local fallback SHALL NOT admit it.

#### Scenario: Quota store outage
- **WHEN** the shared backend cannot decide a request
- **THEN** both replicas refuse protected work without invoking the import handler.
