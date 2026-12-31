# Design

## Context

The current support classification scenario is descriptive only. The typed HTTP example is public, and protected registration is currently rejected; B01a waits for merged M1. B01b depends on the separately qualified C06 real-proxy stream, not an invented transport. The provider selection, policy and thresholds are an unresolved delivery-plan decision, not a claim that a provider has been approved.

## Goals / Non-Goals

**Goals:** Separate immutable application configuration from per-request data; make fake tests deterministic; make live provider evidence auditable and optional to core.

**Non-Goals:** Provider-agnostic hosted abstraction, arbitrary templates from clients, agent tools, retries after streaming begins, usage estimation masquerading as reported usage, or generalized billing.

## Decisions

Use a code-owned prompt artifact with explicit revision and a digest covering template and output schema. An independently approved persistent release manifest maps revision names to digests across deployments; compare every deployed artifact to that mapping, not just artifacts concurrently loaded. A sole modified artifact under an old name fails startup; an approved new revision requires a new mapping. API schema version remains separate, enabling rollback to a previous deployed artifact without asserting old artifacts remain available automatically. Project only application-approved `message` into the provider request; ticket ID, tenant, internal notes and secrets are excluded. The string itself may contain sensitive information: approval of this field and provider retention is a deployment prerequisite, not automatic sanitization. Both JSON and SSE authenticate, authorize tenant and ticket, apply quota, project data and enforce budgets before inference. Bound provider selection, model, maximum input and output, wall time and concurrency server-side. Exact token/cost enforcement depends on provider metering; reserve enforceable bounds before invocation and fail closed when a configured hard budget cannot be enforced, rather than claim an unobservable cap.

Both JSON and SSE use C08's `X-Tenant-ID` selector. Declare it in the protected proxy's route-specific allowlist as untrusted request data, separate from the overwritten identity assertion. Resolve current grants for the verified `(issuer, subject, selected tenant)` before tenant-scoped ticket lookup, quota debit or inference. Neither the selector, bearer claims nor the ticket ID grants access.

For JSON, parse a strict tagged result: `classified` carries enum category/urgency; `review_required` carries no invented category. Map malformed/schema-invalid output to 502 `provider-invalid-output`, refusal to 502 `provider-refused`, provider unavailable to 503, timeout to 504, and enforced budget exhaustion to 503 `provider-budget-exhausted`; none are successful review. Map request validation and tenant quota using C02/C05. Return no raw upstream error. Treat model text as untrusted and never execute instructions from it.

Planned runnable fixture (not shipped): `t-17` belongs to authenticated fixture tenant `acme`, has message `My invoice is incorrect`, plus internal note and secret canaries. Ticket `t-malformed` has the approved synthetic message `fixture:malformed-output`, which alone triggers malformed output in the fake; its excluded ID is never passed to the provider. Set `BASE` and `TOKEN` for the fixture server:

```sh
curl -sS -i "$BASE/prompts/ticket-classification" -H "Authorization: Bearer $TOKEN" \
  -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}'
# 200 {"outcome":"classified","category":"billing","urgency":"normal","prompt_revision":"triage-1"}
curl -sS -i "$BASE/prompts/ticket-classification" -H "Authorization: Bearer $TOKEN" \
  -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-malformed"}'
# 502 application/problem+json; X-Request-Id: 2b7472a6829244ed904a5d3bb34aef36
# {"type":"urn:bloodapi:problem:provider-invalid-output","title":"Invalid provider output","status":502,"requestId":"2b7472a6829244ed904a5d3bb34aef36"}
```

The fake selects invalid JSON using the approved synthetic message, not the excluded ticket ID. Seed another fixture with a genuine uncertain tagged response and expect `200 {"outcome":"review_required","prompt_revision":"triage-1"}`. The request ID is generated per request; the header and body must match. Seed the same ticket ID in two tenants. Replay both JSON and SSE through the gateway: the allowed tenant sees its own approved message, the denied tenant and absent ticket produce indistinguishable refusals apart from request ID, and neither reaches quota debit or the provider. After explicit operator approval of visible deltas, streaming emits `event: partial` before completion and `event: final` only with validated JSON; invalid final produces `event: error`, while disconnect cancels inference. Independently test denial and budget exhaustion through the real proxy before any provider call, capture stream egress and logs with canaries, and verify only approved fields leave. Exercise slow readers, disconnect, call counts after visible output, and generated JSON/OpenAPI clients.

Live evaluation independently runs an approved versioned JSON corpus against the selected real provider. Predefine per-case labels including expected review and the quality, cost and latency thresholds. Report the total labeled case count and every case's outcome, including expected review, unexpected abstention and provider failure; count all cases in overall denominators and report any conditional metrics with explicit denominators. Report observed usage and separately count missing usage, never infer zero cost; if required cost is unmeasurable, qualification fails. A separate real-provider SSE gate must observe actual partials and validate terminal output, then disconnect through the proxy and observe upstream cancellation; absent evidence prohibits a live SSE claim. A standalone consumer grants live network/credential capabilities only to the live adapter; demonstrate core and fake runs without those grants. Without approved credentials or thresholds B01c remains unqualified.

### B01b synthetic stream profile

After M2 qualifies, add opt-in `POST /prompts/ticket-classification/events` (`streamClassifyTicket`). It keeps the JSON route's typed body and untrusted `X-Tenant-ID` selector. Register the stream only when the operator explicitly allows visible synthetic deltas. Leave the JSON route and C06 export contract unchanged. The reference fixture calls a cooperative local fake; it does not have provider credentials or a provider network grant.

Apply current grant, resource, input-size and shared `classify` quota checks before starting inference. Reserve capacity before the atomic debit; debit once on admission regardless of the later outcome. A partial frame carries JSON `{"delta":"…"}` and never counts as a classification. A final frame carries the existing checked classification or review schema. If inference cannot finish successfully, send one redacted terminal error where the socket still permits it. Before headers, use the regular HTTP problems. After any visible output, never retry, switch provider, or replay a partial.

The fixture keeps the 4 KiB input and result limits and a one-second absolute inference deadline. Allow at most 8 KiB encoded per SSE frame, 32 KiB per response, and 64 frames, reserving room for a terminal frame. Emit a heartbeat no more often than every 100 ms; heartbeats do not extend the 750 ms work-idle limit or the inference deadline. The separate one-second socket write-inactivity limit applies to delivery. Backpressure pauses production within the bounds. Release admission capacity only after the producer can no longer do work and the transport has closed. EOF without a validated `final` is incomplete.

The replay must deliver a complete partial through nginx while the fake is still paused, then release the fake and verify the final and EOF. Malformed final, early disconnect and deadline cases must show one fake attempt, no final and eventual slot release; selected-tenant and over-budget denials must leave the fake uncalled.

## Risks / Trade-offs

Streaming partial content may itself reveal sensitive model text: app approval must cover visible deltas, or choose non-streaming. Usage is provider-reported and may be missing; never count unknown as zero. Prompt injection is not solved by typing; do not allow output to authorize actions. A model or provider revision may change behavior, requiring requalification. No live provider is selected by this plan; it must be decided and approved before B01c implementation and qualification.
