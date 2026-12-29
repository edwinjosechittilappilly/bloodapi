# Tasks

## 1. C07 HTTP policy

- [ ] 1.1 After M1 and C06 merge, add eligible GET policy and conditional response handling without bypassing output validation, current tenant/resource authorization or stream response-head policy. Forward If-None-Match through the qualified edge and generate bodyless 304 OpenAPI from the same operation declaration.
- [ ] 1.2 Test supported non-array catalog DTO, matching bodyless 304 and metadata; change content and revalidate with only the old tag for 200; separately test weak tags, wildcard, current-tag list and variant Vary. Through the qualified edge obtain a protected validator, confirm matching 304, revoke, repeat identical request and assert denial without validator; test cross-tenant and absent resources.
- [ ] 1.3 Test literal no-store on all sensitive responses, including private ticket success, errors and actual C06 streams, including real proxy cache behavior for two tenants; assert no personalized cross-tenant reuse and no accidental default public caching.

## 2. C07 example and independent acceptance

- [ ] 2.1 Deliver runnable public category catalog and protected ticket example under `examples/support-triage/` plus `docs/core/http-caching.md` with prerequisites, exact run commands, requests and actual 200/304/denial headers and bodies; distinguish HTTP caching from application cache, prompt reuse and idempotency. Coordinate documentation and example index links with integration owner before merge.
- [ ] 2.2 Independently replay the guide against exact-head listener and qualified proxy, check byte-empty 304 and matching OpenAPI, revocation before conditional evaluation, live stream no-store and two-tenant cache isolation; compare both index links and record evidence. Require distinct model-vendor reviewers and hosted CI before merge.
