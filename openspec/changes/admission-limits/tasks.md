# Tasks

## 1. C05 admission

- [ ] 1.1 After C03 and C04 merge and qualify, implement optional configured edge abuse controls and single-replica local usage quota with server-owned entitlements, Free 100/Pro 10000 weekly calls, explicit principal+route override precedence and fail-closed unknown mappings; keep shared Redis atomic implementation and outage tests in B06b.
- [ ] 1.2 With a deterministic UTC clock, test Monday reset, Free/Pro and override limits, exact boundary contention, 429 stable correlated type and preserved Retry-After, tenant/principal/route isolation, bounded state, and upgrade/downgrade preserving consumption including over-ceiling denial.
- [ ] 1.3 Test ordered accounting progression: invalid parsing/binding/schema, denied auth, exhausted quota and overloaded/unready 503 debit zero; valid admitted call debits exactly once even when later execution fails; independent edge abuse meter may count invalid requests. Exercise partial bodies, drain, disconnect and exactly-once release after work stops.
- [ ] 1.4 Add authenticated self usage limit/used/remaining/resets_at, unmetered by default; verify current entitlement, no peer disclosure, plan changes and reset consistency.

## 2. C05 delivery and independent acceptance

- [ ] 2.1 Add synchronous two-tenant support export and self-usage example under `examples/support-triage/` and `docs/core/limits.md`; document prerequisites, exact run commands, sample config, 200/429/503, usage progression and single-replica/restart limits. Coordinate `docs/README.md` and `examples/support-triage/README.md` links with the integration owner before merge.
- [ ] 2.2 Independently replay exact-head examples and narrow real-listener concurrency/authority cases, compare guide and index links with actual wire responses, and require distinct model-vendor reviewers and hosted CI before merge. B06b's atomic Redis two-replica and fail-closed outage qualification remains a separate PR.
