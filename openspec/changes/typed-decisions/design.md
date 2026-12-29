# Design

## Context

The current typed HTTP example registers a public ticket operation; `src/contracts/registry.blood` currently rejects protected operations. C04 is planned separately, so C08 must wait for its merged authorization seam rather than assume it already works. The existing support scenario is illustrative, not executable. See proposal.md.

## Goals / Non-Goals

**Goals:** Keep evaluator inputs explicit and independently testable; apply authorization and trusted fact lookup outside the evaluator; preserve C01/C02 output validation and C04 concealment.

**Non-Goals:** Built-in model provider, policy language, automated queue changes, durable auditing or cross-version replay service.

## Decisions

Register an app-owned decision version and pure typed function using the existing operation declaration. The `X-Tenant-ID` selector is untrusted: authenticate, bind the selected tenant to current grants for the verified issuer and subject, then apply quota and tenant-scoped resource lookup, resolve any app-injected judgment, and call the evaluator. Neither selector nor ticket ID grants authority; body facts cannot override trusted facts. The app selects its version; retaining historic versions is its explicit deployment choice. A deterministic fixture tests the judgment boundary without B01. Separate C08 code does not depend on C05; its integrated post-C05 gate exercises the existing limiter. Returning a boolean loses review/failure distinctions; executing queue changes makes replay unsafe.

Planned executable synthetic fixtures (not current endpoints): seed `acme` with `t-17` (billing, entitlement active), `t-18` (unknown category), and `other` with both `t-17` (different facts) and `t-99`. Set `BASE`, `TOKEN` to the fixture server and an issuer/subject granted only acme, then:

```sh
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}'
# 200 {"outcome":"route","queue":"billing","reasons":["active_billing_entitlement"],"decision_version":"1"}
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-18"}'
# 200 {"outcome":"review_required","reasons":["insufficient_category_evidence"],"decision_version":"1"}
curl -sS -i "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-99"}'
# 404 application/problem+json; X-Request-Id: 767af82761a848d580df984c60ea49d8
# {"type":"urn:bloodapi:problem:not-found","title":"Not Found","status":404,"requestId":"767af82761a848d580df984c60ea49d8"}
```

C02 supplies the `404` type and generates a request ID per response. Verify that the header and the body carry the same ID. Selecting `other` for `t-17` is denied before lookup and quota, even though the same ID exists there; `acme` returns only its own facts. Exercise absent ID and untrusted body fields too. Provider-unavailable fixture returns a documented 503, never review. Independently replay the truth table twice, unchanged ticket/queue snapshots, wire/schema/client, same-ID tenant isolation and injected judgment failures. After C05 integration exhaust the acme quota and assert `429`, `Retry-After` when known, and zero evaluator and judgment calls. No credentials for an external service are required.

## Risks / Trade-offs

Judgment inputs can be misleading if app code labels failure as uncertainty; keep distinct types at the boundary. Exact retained-version replay requires retaining code and inputs and is not a framework storage promise. Do not ship a protected route before C04 proves the trust boundary.
