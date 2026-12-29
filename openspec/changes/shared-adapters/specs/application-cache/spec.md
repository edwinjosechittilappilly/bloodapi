# Spec Delta

## Purpose

Reuse approved support catalog reads while preserving tenant authorization and a documented cross-replica freshness boundary.

## ADDED Requirements

### Requirement: B06 authorized bounded cache
The application cache SHALL be opt-in and bounded, authorize every read, and scope cache keys to tenant, effective authorization and applicable data/schema/model versions. It SHALL NOT cache sensitive ticket responses by default.

#### Scenario: Revocation after fill
- **WHEN** a principal loses queue access after an authorized cache fill
- **THEN** the next lookup is denied without revealing the cached data or resource existence.

### Requirement: B06 cross-replica invalidation
The cache SHALL guarantee that a lookup linearized after acknowledged invalidation cannot return the invalidated version, even if an older fill completes later; reads already linearized may finish. Failure to establish that guarantee SHALL bypass the cache safely or fail.

#### Scenario: Fill overlaps invalidation
- **WHEN** replica A pauses an old fill and replica B commits the catalog update and acknowledges invalidation
- **THEN** new authorized lookups on both replicas while the old fill remains paused, and again after it is released, cannot observe the old value.
