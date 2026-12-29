# Design

## Context

`src/lifecycle/lifecycle.blood` owns a mutex-protected completed-body capacity gate and defers release on handler return. It is not a tenant quota or proof of cancellation after detached work. `src/http/dispatch.blood` validates buffered operations; C04 is a planned protected ingress with current-grant checks, not authority already present in this checkout. M0 recorded partial-body and drain hazards. Implementation waits for C03/C04 merged and qualified, not their proposals alone.

## Goals / Non-Goals

Combine lifecycle, authorization and local quota without bypass or leaks. No distributed quota, identity verifier, or billing ledger. B06b owns atomic shared quota and fail-closed backend outage tests.

## Decisions

After complete-body, successful C01 parse/bind/schema validation, C04 authentication and authorization, reserve C03 execution capacity; only then atomically check and debit usage. On quota refusal release the reservation, invoke no handler, and debit nothing; capacity refusal, invalid input and denied authorization likewise cost no usage. Later handler failures still cost one call. Edge abuse-rate controls are independently configurable and may count invalid requests; they do not substitute for application allowance. C05 owns a stable correlated 429 Problem Details mapping and must preserve integer Retry-After rounded up to the known reset through all response layers. Unavailability, overload and unknown or unavailable entitlement return 503 without a fabricated retry value.

Server-owned entitlement maps verified issuer/subject and authorized tenant to a tier. Resolve a server-configured exact principal-and-route override before that tier's route allowance; reject duplicate or ambiguous overrides at startup. Unknown tier, missing required mapping or unavailable entitlement source fails closed, never selects Free or trusts a caller header. A stable meter key is `(tenant, issuer, principal, operation, UTC-week-start)` and excludes mutable tier: on upgrade preserve used and apply the new ceiling; on downgrade preserve used, floor remaining at zero and block if already at or above ceiling. UTC weeks begin Monday 00:00, with resets_at the next Monday; use an injected clock and safe atomic boundary behavior. Reject unsafe clock rollback rather than grant extra usage. Bound local state; never evict a live debt to admit a new key. Usage reads apply current authorization, return limit, used, max(0, limit-used), and resets_at for self only, and do not debit by default.

Illustrative human-readable application config (principal names are server-managed, not client headers):

```yaml
usage:
  window: calendar_week_utc
  tiers:
    Free: { exports: 100 }
    Pro: { exports: 10000 }
  overrides:
    - { tenant: acme, principal: service-importer, route: exports, limit: 12000 }
  self_read_metered: false
```

Only this weekly fixed window is qualified by C05; other named windows require explicit future qualification. A shared, atomic Redis adapter is optional and belongs to B06b, which must fail required metered work closed with 503 when unavailable. This is not a billing ledger.

Ownership spans actual execution including cancellation and join, not merely sending an error; late or duplicate cleanup cannot release someone else's slot. Preserve C03 health exemptions and drain ordering. The optional local adapter is appropriate only for a single replica: restarts reset its state, so it provides no durable hard quota. The B06b shared adapter and its outage policy are not implemented here.

Example: authorized `POST /tenants/acme/exports` with `{"source":"batch-1"}` returns `200` and `{"exported":1}`; after 100 Free calls it returns C05 correlated `429` with `Retry-After` equal to seconds until Monday and `application/problem+json`. `GET /tenants/acme/usage/self?route=exports` returns `{"limit":100,"used":100,"remaining":0,"resets_at":"2027-01-04T00:00:00Z"}` for a request on the preceding Sunday, without charging usage. Tenant beta remains eligible. The 429 stable type is defined by C05, with C02 correlation and redaction conventions.

## Risks / Trade-offs

Concurrent quota and lifecycle locks can race or deadlock: use one ordered admission boundary, test barrier-controlled contention and drain, never release early. A local policy is not a cluster cap. If the pinned worker cancellation cannot stop and join, keep this PR unqualified rather than inventing capacity recovery.
