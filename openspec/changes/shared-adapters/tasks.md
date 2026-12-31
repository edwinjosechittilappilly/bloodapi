# Tasks

Planning `bloodapi-97n.38`; feature `bloodapi-97n.19`. After approval create child Beads per task; B06a and B06b are independently reviewed PRs.

## 1. B06a catalog cache after C04 and C07

- [ ] 1.1 Approve backend/version, authoritative update/invalidation transaction or equivalent proven consistency boundary, scope, memory and TTL limits, failure bypass and linearization guarantee.
- [ ] 1.2 Implement explicitly enabled cache with per-hit current authorization, scoped/versioned keys and generation-fenced invalidation; avoid stale publication by in-flight fills.
- [ ] 1.3 Add runnable support-triage catalog example and `docs/batteries/application-cache.md` with positive request, returned version, revoked-reader error, cache bounds, freshness, outage and invalidation instructions.
- [ ] 1.4 Independently pause a stale fill, commit and acknowledge invalidation, then check fresh authorized reads on both replicas while the fill remains paused and again after release; also verify tenant and permission revocation, safe outage handling, bound/expiry and fewer authoritative reads. Record backend topology and exact head.

## 2. B06b aggregate limiter after C05

- [ ] 2.1 Qualify and pin the optional Redis reference adapter, UTC clock/window and topology, including atomic multi-limit all-or-nothing check/debit, same-slot tenant key co-location for any supported cluster, unexpired counter retention, failover and persistence; reject unqualified configurations and record counter-loss limitations.
- [ ] 2.2 Implement authenticated principal/tenant/route meters with current server-side tier and per-principal override, stable counter identity across ceiling changes, Monday UTC weekly window/TTL, authorized limit/used/remaining/resets_at view, and all-or-nothing atomic checks; return 503 for unavailable or ambiguous state and 429 with Retry-After for definite exhaustion.
- [ ] 2.3 Add runnable two-replica support import example and `docs/batteries/shared-limiter.md` showing weekly Free 100 versus Pro 10,000, overrides, usage and reset, accepted/exhausted/outage responses and operator recovery; distinguish local abuse/overload from business quota and billing. Document separate result-cache/counter namespaces, credentials and recommended deployments/eviction policies, plus Redis failover and counter-loss limits.
- [ ] 2.4 Independently contend two real app replicas against the same actual Redis adapter across simultaneous limits, Free and Pro and two same-tier principals, overrides, tenants, route and configuration changes; assert all-or-nothing debit, no over-admission, and the new limit with unchanged used and reset after tier changes. Exercise UTC boundary/TTL, result-cache flush/eviction without quota refill, counter eviction/failover qualification and store outage 503 without handler entry; record exact head, topology and counts. Coordinate index links with integration owner.
