# Design

## Context

The current typed HTTP example registers a public ticket operation; `src/contracts/registry.blood` currently rejects protected operations. C04 is planned separately, so C08 must wait for its merged authorization seam rather than assume it already works. The existing support scenario is illustrative, not executable. See proposal.md.

## Goals / Non-Goals

**Goals:** Keep evaluator inputs explicit and independently testable; apply authorization and trusted fact lookup outside the evaluator; preserve C01/C02 output validation and C04 concealment.

**Non-Goals:** Built-in model provider, policy language, automated queue changes, durable auditing or cross-version replay service.

## Decisions

Register an app-owned decision version and pure typed function using the existing operation declaration. The handler authenticates, authorizes resource access, reads tenant-scoped facts, optionally resolves an app-injected typed judgment, and then calls the evaluator. It never accepts entitlement, scope or a provider answer as a trusted client field. The app selects its version; supporting retained historic versions is the app's explicit deployment choice. A deterministic fixture tests the judgment boundary without bringing B01 into core. Returning a boolean would lose the review and failure distinctions; executing queue changes within the evaluator would make replay unsafe.

Planned executable synthetic fixtures (not current endpoints): seed tenant `acme` with `t-17` (billing, entitlement active), `t-18` (unknown category), and tenant `other` with `t-99`. Set `BASE`, `TOKEN` to the fixture server and an acme reader token, then:

```sh
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}'
# 200 {"outcome":"route","queue":"billing","reasons":["active_billing_entitlement"],"decision_version":"1"}
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"ticket_id":"t-18"}'
# 200 {"outcome":"review_required","reasons":["insufficient_category_evidence"],"decision_version":"1"}
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"ticket_id":"t-99"}'
# 404 application/problem+json: {"type":"https://bloodapi.dev/problems/not-found","title":"Not Found","status":404,"request_id":"<generated>"}
```

The example Problem Details type is the planned fixture contract and must match C02's actual type at integration; `<generated>` denotes a dynamic correlation value. Exercise absent ID and untrusted body fields too. Provider-unavailable fixture returns a documented 503, never review. Independent verification: run a truth table of every rule branch twice, assert identical outputs and unchanged ticket/queue snapshots, run wire/schema/client and cross-tenant comparisons against the integrated listener, and inject timeout/invalid judgment; no external credentials.

## Risks / Trade-offs

Judgment inputs can be misleading if app code labels failure as uncertainty; keep distinct types at the boundary. Exact retained-version replay requires retaining code and inputs and is not a framework storage promise. Do not ship a protected route before C04 proves the trust boundary.
