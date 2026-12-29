# Spec Delta

## Purpose

Enforce one aggregate support-import quota consistently across service replicas and reject protected work when the quota backend is unavailable.

## ADDED Requirements

### Requirement: B06 atomic shared quota
The optional Redis reference limiter SHALL atomically check and debit all applicable business quotas or debit none across replicas; unsupported multi-key topologies SHALL fail closed. A definite exceeded quota SHALL return 429 and Retry-After when known.

#### Scenario: Two-replica contention
- **WHEN** simultaneous requests reach two replicas sharing applicable tenant and principal quotas
- **THEN** admitted work does not exceed any cap, all applicable debits happen together, and another tenant and another principal remain independent.

### Requirement: B06 scoped configurable quota
The limiter SHALL apply configurable limits by authenticated principal, selected tenant, route and current server-side tier, with principal overrides taking precedence. Counters SHALL use collision-free stable meter, tenant, principal, route and UTC-window dimensions as applicable, not tier name or mutable ceiling. Tier or configuration changes SHALL preserve used counts within the same window.

#### Scenario: Weekly tiers and override
- **WHEN** two authenticated Free principals and a Pro principal use the same route, with one Free principal assigned an explicit override
- **THEN** each has its own usage, the override takes precedence, and default weekly ceilings are 100 Free and 10,000 Pro in the example.

#### Scenario: Tier changes without reset
- **WHEN** an operator changes a principal's tier or ceiling during an active window
- **THEN** subsequent decisions apply the new limit to existing used count rather than creating a fresh allowance.

### Requirement: B06 calendar usage information
The reference Redis quota profile SHALL use fixed calendar weeks beginning Monday 00:00 UTC, with a UTC window identity and counter expiry no earlier than the next boundary. Authorized usage information SHALL expose limit, used, remaining and resets_at.

#### Scenario: Week boundary
- **WHEN** an authorized caller requests usage during the example week
- **THEN** the service reports that principal's used count, remaining allowance and next Monday 00:00 UTC reset.

### Requirement: B06 counter isolation and retention
Quota counters SHALL be isolated from optional result-cache keys, credentials and lifecycle operations. Cache flush, invalidation or eviction SHALL NOT refill quota. The qualified counter deployment SHALL NOT silently evict unexpired authoritative counters or silently lose accepted debits; if counter correctness cannot be established, protected metered work SHALL fail closed.

#### Scenario: Result cache flush
- **WHEN** the result cache is flushed or evicted during an active quota window
- **THEN** the quota usage remains unchanged and both replicas enforce the same remaining allowance.

### Requirement: B06 fail closed on backend failure
Protected metered work SHALL fail with 503 and not execute when the shared backend is unavailable or the debit outcome is uncertain; local fallback SHALL NOT admit it.

#### Scenario: Quota store outage
- **WHEN** the shared backend cannot decide a request
- **THEN** both replicas refuse protected work without invoking the import handler.
