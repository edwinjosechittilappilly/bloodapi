# Design

## Context

SPEC B06, C04/C05/C07 and `research/feature-exploration.md` distinguish app caching, HTTP caching and shared quota. Local quota is per replica and cannot prove an aggregate cap. Decisions must be reviewed before their independent implementation slices.

## Goals / Non-Goals

**Goals:** Explicit bounded catalog reuse with cross-replica invalidation semantics; atomic tenant/principal/route quota across two replicas and closed outage behavior.

**Non-Goals:** Transparent sensitive response caching, semantic caching, provider prompt reuse, idempotency, shared concurrency or spend ledger.

## Decisions

B06a caches only reviewed queue catalog data. Every lookup authorizes before cache access; keys include tenant, effective authorization scope, data and schema version, and model version if applicable. A selected shared backend supplies a linearizable per-key generation: invalidation atomically advances it, cache hits and fills verify generation at their linearization point, and an old fill cannot publish after invalidation. If the guarantee cannot be met, bypass cache against authoritative storage or fail rather than serve stale. A lookup linearized before invalidation may complete afterward; one linearized after its acknowledgement must not return the invalidated version. Set and document explicit TTL, size and eviction limits; invalidation must be coupled to the authoritative catalog update by a proven consistency boundary or the capability is not qualified. Permission is always checked currently, regardless of cached scope.

B06b uses an approved backend's atomic operation to check and debit a shared tenant/principal/route quota in one transaction, with authoritative backend time and documented window and recovery. Simultaneous replicas cannot over-admit. Backend timeout, uncertain result or outage yields `503` and no protected metered work, not local fallback. A definite denial returns `429` and `Retry-After` when known; quotas and concurrency are separate.

Example: `GET /queues/billing` by fixture tenant returns `200 {"queue_id":"billing","version":2}` after invalidation; a revoked reader gets uniform `404`, not a cache hit. `POST /imports` against two replicas under one limit returns permitted `202` until the aggregate cap, then `429` with `Retry-After`; during backend outage it returns `503` Problem Details with no import started. These are planned examples, not observed wire results.

## Risks / Trade-offs

A cache may increase consistency cost rather than save reads; qualify only if the measured read reduction and consistency boundary hold. An atomic backend can be unavailable or produce ambiguous outcomes; fail-closed may reduce availability. Select and pin backend and deployment topology in each decision before code; record TTL, consistency, failure and operator recovery.
