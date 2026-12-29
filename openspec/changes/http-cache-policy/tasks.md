# Tasks

## 1. C07 HTTP policy

- [ ] 1.1 After M1 and C06 merge, add eligible GET policy and conditional response handling without bypassing output validation, current tenant/resource authorization or stream response-head policy.
- [ ] 1.2 Test public catalog 200/ETag, matching bodyless 304 with headers, nonmatch and changed content 200, weak/list/wildcard validators, variant Vary, and no conditional success for a revoked, cross-tenant or absent protected resource.
- [ ] 1.3 Test literal no-store on private ticket responses, errors and actual C06 streams, including real proxy cache behavior for two tenants; assert no personalized cross-tenant reuse and no accidental default public caching.

## 2. C07 example and independent acceptance

- [ ] 2.1 Deliver runnable public category catalog and protected ticket example under `examples/support-triage/` plus `docs/core/http-caching.md` with requests and actual 200/304/denial headers and bodies; distinguish HTTP cache policy from application cache, prompt reuse and idempotency.
- [ ] 2.2 Independently replay the guide against exact-head listener and proxy, check byte-empty 304, revocation before conditional evaluation, live stream no-store and two-tenant cache isolation; record evidence and require different-vendor review and hosted CI before merge.
