# Tasks

## 1. C05 admission

- [ ] 1.1 After C03 and C04 are merged and qualified, integrate local quota and atomic lifecycle admission using authorized principal/tenant/operation; reject unavailable authority or state without invoking handlers.
- [ ] 1.2 Add deterministic-clock tests for burst, refill, Retry-After rounding, exhausted tenant A versus tenant B, route/principal isolation, bounded state, and simultaneous contention at the exact quota boundary.
- [ ] 1.3 Verify exact charging for success, rejected quota, capacity/unready 503, validation failure, handler failure and repeated cleanup; verify no body-partial reservation, slot release only after stopped work, disconnect, drain race and accepted-idle socket refusal.

## 2. C05 delivery and independent acceptance

- [ ] 2.1 Add synchronous two-tenant support import under `examples/support-triage/` and `docs/core/limits.md`; include runnable request, 200, 429 with Retry-After, 503, settings, cleanup and explicit per-replica/restart limitation; no aggregate claim.
- [ ] 2.2 Independently replay exact-head examples and narrow real-listener concurrency/authority cases with a different reviewer; compare guide with wire responses and capture evidence, then require hosted CI and exact-head review before merge. B06b's two-replica shared-backend and outage qualification remains a separate PR.
