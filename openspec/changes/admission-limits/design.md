# Design

## Context

`src/lifecycle/lifecycle.blood` owns a mutex-protected completed-body capacity gate and defers release on handler return. It is not a tenant quota or proof of cancellation after detached work. `src/http/dispatch.blood` validates buffered operations; C04 is a planned protected ingress with current-grant checks, not authority already present in this checkout. M0 recorded partial-body and drain hazards. Implementation waits for C03/C04 merged and qualified, not their proposals alone.

## Goals / Non-Goals

Combine lifecycle, authorization and local quota without bypass or leaks. No distributed quota, identity verifier, or billing ledger. B06b owns atomic shared quota and fail-closed backend outage tests.

## Decisions

After complete-body and authentication/authorization, form keys from verified issuer/subject, authorized tenant and registered operation ID, never raw forwarding headers. Bound key storage; reject new keys with 503 if state cannot be safely allocated rather than evicting live debt. Use monotonic-clock token buckets with configured burst/refill and deterministic clock fixtures. Under one concurrency-safe admission transaction recheck readiness and capacity before token debit; quota denial does not reserve capacity, capacity denial does not debit. Any policy failure fails closed. An accepted attempt costs one token even if handler validation or execution subsequently fails; define validation ordering in guide and fixture. If authority or validation prevents admission, no charge. Return 429 with integer Retry-After rounded up when known; 503 for overload/unavailability with no invented retry estimate. Limit unauthenticated traffic at the trusted edge, not with forged identities.

Ownership spans actual execution including cancellation and join, not merely sending an error; late or duplicate cleanup cannot release someone else's slot. Preserve C03 health exemptions and drain ordering. C05 is per process: replicas can each admit their configured rate, and restarts reset local state. Do not imply hard quotas across restart. The B06b profile later adds an atomic backend and 503 outage policy; it is not implemented here.

Example wire contract: authorized `POST /tenants/acme/imports` with `{"source":"batch-1"}` returns `200` and `{"imported":1}` after synchronous completion; after the configured burst it returns `429`, `Retry-After: 1`, `application/problem+json`, `{"type":"...","status":429}`; the same request for tenant beta succeeds. C02 owns actual stable type and correlation fields.

## Risks / Trade-offs

Concurrent quota and lifecycle locks can race or deadlock: use one ordered admission boundary, test barrier-controlled contention and drain, never release early. A local policy is not a cluster cap. If the pinned worker cancellation cannot stop and join, keep this PR unqualified rather than inventing capacity recovery.
