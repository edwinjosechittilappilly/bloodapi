# Design

## Context

SPEC B06, C04/C05/C07 and `research/feature-exploration.md` distinguish app caching, HTTP caching and shared quota. Local quota is per replica and cannot prove an aggregate cap. Decisions must be reviewed before their independent implementation slices.

## Goals / Non-Goals

**Goals:** Explicit bounded catalog reuse with cross-replica invalidation semantics; atomic tenant/principal/route quota across two replicas and closed outage behavior.

**Non-Goals:** Transparent sensitive response caching, semantic caching, provider prompt reuse, idempotency, shared concurrency or spend ledger.

## Decisions

B06a caches only reviewed queue catalog data. Every lookup authorizes before cache access; keys include tenant, effective authorization scope, data and schema version, and model version if applicable. A selected shared backend supplies a linearizable per-key generation: invalidation atomically advances it, cache hits and fills verify generation at their linearization point, and an old fill cannot publish after invalidation. If the guarantee cannot be met, bypass cache against authoritative storage or fail rather than serve stale. A lookup linearized before invalidation may complete afterward; one linearized after its acknowledgement must not return the invalidated version. Set and document explicit TTL, size and eviction limits; invalidation must be coupled to the authoritative catalog update by a proven consistency boundary or the capability is not qualified. Permission is always checked currently, regardless of cached scope.

B06b selects Redis as the optional reference adapter, subject to a tracked provider qualification of the actual deployment and topology; if it fails, no Redis support is claimed. Use current server-side tenant/principal tier and route policy, never a client-supplied tier; explicit per-principal overrides take precedence over tier defaults. Each configured rule has a stable meter ID and collision-free encoded tenant, authenticated principal, route and UTC window dimensions as relevant. Do not put tier name or mutable ceiling in counter identity: a mid-window tier or limit change changes the ceiling against existing used count, without resetting usage. Record policy version for audit separately, not as a fresh counter. The example weekly calendar window starts Monday 00:00 UTC; window ID is its UTC start, and counter TTL reaches at least the next boundary. Default fixture limits are Free 100 and Pro 10,000 calls per principal per week, with authorized `limit`, `used`, `remaining = max(0, limit - used)` and `resets_at` reporting.

The actual Redis adapter atomically checks every applicable limit and debits all or none for one admitted request. Redis Cluster multi-key operations are supported only when all relevant tenant-scoped keys are co-located in one hash slot and independently proven; otherwise reject the topology or fail closed, never claim cross-slot atomicity. Simultaneous replicas cannot over-admit. Backend timeout, uncertain result, unavailable counter state or outage yields `503` and no protected metered work, not local fallback. A definite denial returns `429` and `Retry-After` when known. Business quota counters are not a billing ledger; separate them from local abuse limits and concurrent-work overload.

Keep result-cache and quota-counter namespaces, repository/client credentials, and lifecycle controls separate; recommend independent deployments and eviction policies. Cache flush, invalidation, expiry or eviction must never clear quota counters or restore allowance. Qualify Redis quota configuration against eviction of authoritative unexpired counters and fail closed if that guarantee cannot be maintained. Explicitly document failover, persistence, restore and counter-loss limitations; do not claim strict aggregate quota on a topology where failover or recovery can silently lose accepted debits.

Example: `GET /queues/billing` by fixture tenant returns `200 {"queue_id":"billing","version":2}` after invalidation; a revoked reader gets uniform `404`, not a cache hit. To test the consistency boundary, pause an old fill on replica A, acknowledge the committed update and invalidation, and issue new authorized reads to both A and B while the fill remains paused; then release the fill and repeat reads on both replicas. Neither set may observe the old value.

For support imports, `POST /imports` for an authenticated Free agent on Monday 2026-12-28 returns `202` and the authorized usage view reports `{"limit":100,"used":1,"remaining":99,"resets_at":"2027-01-04T00:00:00Z"}`. Upgrading that agent to Pro changes `limit` to `10000` and `remaining` to `9999`; `used` stays `1` and `resets_at` stays the same. Concurrent requests to either replica share each principal's counter. A definite limit returns `429` with `Retry-After`; an outage returns `503` Problem Details without starting work. These are planned examples, not observed wire results.

## Risks / Trade-offs

A cache may increase consistency cost rather than save reads; qualify only if the measured read reduction and consistency boundary hold. An atomic backend can be unavailable or produce ambiguous outcomes; fail-closed may reduce availability. Select and pin backend and deployment topology in each decision before code; record TTL, consistency, failure and operator recovery.
