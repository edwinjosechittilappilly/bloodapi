# Tasks

Planning `bloodapi-97n.38`; feature `bloodapi-97n.19`. After approval create child Beads per task; B06a and B06b are independently reviewed PRs.

## 1. B06a catalog cache after C04 and C07

- [ ] 1.1 Approve backend/version, authoritative update/invalidation transaction or equivalent proven consistency boundary, scope, memory and TTL limits, failure bypass and linearization guarantee.
- [ ] 1.2 Implement explicitly enabled cache with per-hit current authorization, scoped/versioned keys and generation-fenced invalidation; avoid stale publication by in-flight fills.
- [ ] 1.3 Add runnable support-triage catalog example and `docs/batteries/application-cache.md` with positive request, returned version, revoked-reader error, cache bounds, freshness, outage and invalidation instructions.
- [ ] 1.4 Independently verify two-replica delayed-fill/invalidation race, tenant and permission revocation, safe outage handling, bound/expiry and fewer authoritative reads; record backend topology and exact head.

## 2. B06b aggregate limiter after C05

- [ ] 2.1 Approve atomic backend/version, key scope, quota window, clock, topology and outage policy; demonstrate its atomic operation is suitable before support claims.
- [ ] 2.2 Implement one atomic shared check/debit and fail-closed `503` for unavailable or ambiguous backend outcomes, retaining `429` and Retry-After for definite quota exhaustion.
- [ ] 2.3 Add runnable two-replica support import example and `docs/batteries/shared-limiter.md` showing accepted, exhausted and outage request/responses, isolation and recovery.
- [ ] 2.4 Independently contend two real app replicas against one actual backend, verify aggregate admission and tenant isolation, then interrupt backend and assert neither handler runs; record exact head and observed counts. Coordinate index links with integration owner.
