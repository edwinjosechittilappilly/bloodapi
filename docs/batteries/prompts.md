# Classify a ticket with a synthetic prompt

This opt-in replay adds `POST /prompts/ticket-classification` to the private BloodAPI gateway. The provider is an in-process fake. It uses synthetic tickets, makes no model API calls, and does not change the ticket.

## Run the replay

Set up the [authenticated ingress example](../../examples/support-triage/auth-edge/README.md#run-the-replay), including its pinned Blood version and Ubuntu prerequisites. From the repository root:

```sh
BLOOD=blood BLOODAPI_PROTECTED_CORE=1 BLOODAPI_PROTECTED_PROMPTS=1 \
  sh examples/support-triage/auth-edge/protected-replay.sh
```

The replay creates disposable issuer credentials and cleans them up. It builds a Blood client from the protected OpenAPI document and uses that client against the running gateway. The document is generated offline; the fixture does not expose a public schema route.

## Send a request

The replay posts `{"ticket_id":"t-17"}` with `X-Tenant-ID: acme` and the fixture's bearer token. For the ticket message `My invoice is incorrect`, the response is `200 OK`:

```json
{"outcome":"classified","category":"billing","urgency":"normal","prompt_revision":"triage-1"}
```

For `t-18`, the fake returns a genuine review result without a category or urgency:

```json
{"outcome":"review_required","prompt_revision":"triage-1"}
```

The gateway verifies the caller before trusting its identity. `X-Tenant-ID` only selects a tenant. Another authorized tenant can classify its own `t-17` and gets a technical result from different ticket data. For an unauthorized tenant, the response matches a missing ticket apart from its request ID.

## Check validation and limits

The selected prompt revision binds the exact template and output schema. Startup rejects changed artifact bytes under `triage-1`. The request accepts only `ticket_id`; callers cannot supply a model, revision, deadline, or budget. The provider receives the reviewed template and the ticket's approved `message` field, never the ticket ID, notes, secrets, or identity headers.

| Case | Result |
| --- | --- |
| Missing or invalid credential | `401` |
| Ticket missing or inaccessible | `404` |
| Recognized method other than POST | `405` with `Allow: POST` |
| Missing or repeated selector, or an unexpected request field | `422` with a field error |
| Fake output is malformed or outside the schema | `502` `provider-invalid-output` |
| Fake refuses the invocation | `502` `provider-refused` |
| Fake unavailable or budget exhausted | `503`, with distinct `provider-unavailable` or `provider-budget-exhausted` types |
| Fake deadline expires | `504` `provider-timeout` |
| Weekly classification allowance is exhausted | `429` with `Retry-After` |

The fixture uses a 1-second deadline, a 4 KiB input budget for the template and message, a 4 KiB output budget, and at most two concurrent requests. Check your own classification usage with `/tenants/acme/usage/self?route=classify`. Admission failures do not invoke the fake. A failure after admission still counts toward the weekly allowance. The log records the revision, the fake model, and reported usage; missing usage is distinct from zero. It never prints the ticket or provider payload.

To receive provisional text before the checked result, [stream a synthetic ticket classification](prompt-streaming.md). Live provider qualification is a separate [delivery milestone](../delivery-plan.md).
