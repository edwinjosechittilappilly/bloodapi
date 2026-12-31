# Support triage reference scenarios

Run the [typed HTTP ticket example](typed-http/README.md) for sample requests, expected responses, and an independently generated client.

The [Problem Details guide](../../docs/core/problem-details.md) includes a failing ticket request and correlated response. The [ingress refusal probe](compat/problem_README.md) exercises failures before app dispatch.

Use the [support export lifecycle replay](lifecycle/README.md) to observe liveness, readiness, and admission during a dependency outage and drain.

The [authenticated ingress replay](auth-edge/README.md) uses a real issuer, verifier, and gateway to check which tokens reach a private Blood listener. The separate [protected ticket replay](../../docs/core/authorization.md) shows application grants for scoped reads, lists, and updates.

The [protected export stream](../../docs/core/streaming.md) sends progress before completion. A disconnect cancels work; clients cannot replay a partial stream.

The remaining scenarios describe planned interfaces. The [compatibility fixture](compat/README.md) runs against the pinned Blood candidate. See the [release specification](../../SPEC.md) for requirement IDs and the [developer docs](../../docs/README.md) for delivery and compatibility evidence. Use synthetic tickets and fixture identities.

## Evaluate a route (core)

A support integration calls the evaluator before placing a ticket in a queue. The authenticated principal supplies the tenant scope; the body never grants it. The service looks up the ticket and entitlement from trusted application data.

```http
POST /decisions/ticket-routing/evaluate HTTP/1.1
Host: localhost
Authorization: Bearer fixture-support-reader
Content-Type: application/json

{"ticket_id":"t-17"}
```

```json
{"outcome":"route","queue":"billing","reasons":["active_billing_entitlement"],"decision_version":"1"}
```

| Given | Expected |
| --- | --- |
| The ticket is visible and has a known billing category. | `200`; no model call, ticket update, or queue write. |
| A principal from another tenant uses the ID. | Same response as a nonexistent ticket (`404` in this example). No model call. |
| The principal has exhausted its quota. | `429` and `Retry-After` for the time-based fixture limiter; no evaluation. |
| A public queue category catalog has not changed. | Conditional `GET` with a matching `If-None-Match` returns `304`; ticket responses remain `no-store`. |

## Classify ambiguous text (prompt battery)

For an unknown ticket category, an opt-in prompt endpoint classifies a synthetic customer message into an allowed `category` and `urgency`. The fixture provider can emit progress over SSE; the final result must pass the same schema as the JSON response. A malformed model value returns a typed provider-output failure, not a fabricated category. A disconnected ephemeral client releases the model concurrency slot. A low-confidence judgment may produce `review_required`; an unavailable provider is a failure, not a low-confidence answer.

## Propose and apply a queue change (run battery)

1. A support agent starts a run with an idempotency key and gets `202` and a run ID. Repeating the same request returns the same run; changing the request under that key gets `409`.
2. The run reads the ticket, emits a proposed queue change, and stops for approval. Client disconnect and worker restart do not clear it. Reconnect with the last event cursor; only subsequent events are sent when the cursor is retained.
3. A supervisor approves the exact pending action. Revoke their permission or alter the action before execution and the ticket must not change. For a valid approval, retrying the worker or approval request must not duplicate the update. If a downstream service cannot confirm an ambiguous write, record it for reconciliation instead of retrying automatically.
4. The completion webhook uses a stable event ID and an example recipient processes it once even if delivery repeats. An optional MCP consumer can look up permitted queues, but cannot change assignments through the exported read-only tool.
