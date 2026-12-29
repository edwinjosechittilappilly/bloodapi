# Design

## Context

The current support classification scenario is descriptive only. The typed HTTP example is public, and protected registration is currently rejected; B01a waits for merged M1. B01b depends on the separately qualified C06 real-proxy stream, not an invented transport. The provider selection, policy and thresholds are an unresolved delivery-plan decision, not a claim that a provider has been approved.

## Goals / Non-Goals

**Goals:** Separate immutable application configuration from per-request data; make fake tests deterministic; make live provider evidence auditable and optional to core.

**Non-Goals:** Provider-agnostic hosted abstraction, arbitrary templates from clients, agent tools, retries after streaming begins, usage estimation masquerading as reported usage, or generalized billing.

## Decisions

Use a code-owned prompt artifact with explicit revision and a digest covering template and output schema; register conflicting revisions as startup errors. API schema version remains separate, enabling rollback to a previous deployed artifact without asserting old artifacts remain available automatically. Project only application-approved `message` into the provider request; ticket ID, tenant, internal notes and secrets are excluded. The string itself may contain sensitive information: approval of this field and provider retention is a deployment prerequisite, not automatic sanitization of its contents. Authenticate, authorize the ticket and quota before loading and projecting text. Bound provider selection, model, maximum input and output, wall time and concurrency server-side. Exact token/cost enforcement depends on provider metering; reserve enforceable bounds before invocation and fail closed when a configured hard budget cannot be enforced, rather than claim an unobservable cap.

For JSON, parse a strict tagged result: `classified` carries enum category/urgency; `review_required` carries no invented category. Map malformed/schema-invalid output to 502 `provider-invalid-output`, refusal to 502 `provider-refused`, provider unavailable to 503, timeout to 504, and enforced budget exhaustion to 503 `provider-budget-exhausted`; none are successful review. Map request validation and tenant quota using C02/C05. Return no raw upstream error. Treat model text as untrusted and never execute instructions from it.

Planned runnable fixture (not shipped): `t-17` belongs to authenticated fixture tenant `acme`, has message `My invoice is incorrect`, plus internal note and secret canaries. Set `BASE` and `TOKEN` for the fixture server:

```sh
curl -sS -i "$BASE/prompts/ticket-classification" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}'
# 200 {"outcome":"classified","category":"billing","urgency":"normal","prompt_revision":"triage-1"}
curl -sS -i "$BASE/prompts/ticket-classification" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"ticket_id":"t-malformed"}'
# 502 application/problem+json: {"type":"https://bloodapi.dev/problems/provider-invalid-output","title":"Invalid provider output","status":502,"request_id":"<generated>"}
```

The fake maps `t-malformed` to invalid model JSON. Seed another fixture with a genuine uncertain tagged response and expect `200 {"outcome":"review_required","prompt_revision":"triage-1"}`. The exact Problem Details URI is a planned contract to reconcile with C02 on integration; `<generated>` is a dynamic request correlation value. Include a missing ticket/cross-tenant denial with no provider call and compare both responses. For streaming the fixture emits `event: partial` before completion and `event: final` only with the same validated JSON; invalid final produces `event: error`, while disconnect cancels inference. Independent verification captures actual outbound request fields and default logs with canaries, tests all fake failure cases and quotas, uses a real proxy with a slow reader and disconnect, counts invocations after visible output, and replays a generated client against JSON/OpenAPI. Live evaluation independently runs an approved, versioned labeled corpus against the selected real provider and reports quality, latency and actual cost against thresholds fixed before running; without approved credentials or thresholds B01c remains unqualified.

## Risks / Trade-offs

Streaming partial content may itself reveal sensitive model text: app approval must cover visible deltas, or choose non-streaming. Usage is provider-reported and may be missing; never count unknown as zero. Prompt injection is not solved by typing; do not allow output to authorize actions. A model or provider revision may change behavior, requiring requalification. No live provider is selected by this plan; it must be decided and approved before B01c implementation and qualification.
