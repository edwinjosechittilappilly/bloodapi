# Stream a synthetic ticket classification

Use Server-Sent Events (SSE) when a client needs progress before a classification is ready. The opt-in endpoint, `POST /prompts/ticket-classification/events`, uses the same `ticket_id` body and tenant selector as the [JSON endpoint](prompts.md). This example runs a local fake, makes no model API calls, and does not update tickets.

## Run the replay

Set up the [authenticated ingress example](../../examples/support-triage/auth-edge/README.md#run-the-replay), including its pinned Blood version and Ubuntu prerequisites. From the repository root:

```sh
BLOOD=blood BLOODAPI_PROTECTED_CORE=1 \
  BLOODAPI_PROTECTED_PROMPT_STREAMS=1 BLOODAPI_PROMPT_DELTAS_APPROVED=1 \
  sh examples/support-triage/auth-edge/protected-replay.sh
```

`BLOODAPI_PROMPT_DELTAS_APPROVED=1` allows the fixture to expose synthetic partial text. The replay sends its own requests, then shuts down the gateway and deletes its credentials.

## Read events as they arrive

This illustrative request assumes you already have a running gateway URL (`$BASE`) and an access token (`$TOKEN`). The replay does not export either value.

```sh
curl --no-buffer --fail-with-body "$BASE/prompts/ticket-classification/events" \
  -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: acme' \
  -H 'Content-Type: application/json' --data '{"ticket_id":"t-18"}'
```

The fake asks for review on `t-18`. Wait for `event: final` before using the typed result:

```text
event: final
data: {"outcome":"review_required","prompt_revision":"triage-1"}
```

| Event | What the client can use |
| --- | --- |
| `partial` | Provisional text in a JSON `delta` field. Do not use it as a result. |
| `final` | A validated classification or `review_required`, using the JSON endpoint's result schema. |
| `error` | A redacted terminal error after streaming has started. No result was produced. |

EOF without a valid `final` is incomplete, even when the HTTP status is `200`. There are no event IDs, resumptions, or automatic inference retries. A disconnect stops the fake; it does not refund an admitted classification. The replay checks both inference deadlines separately and shows nginx close an actual stalled connection when the client stops reading.

## Handle errors before streaming starts

Before opening the stream, the server checks the caller's current grant, the selected ticket, request validation, and admission limits. Those failures are the regular HTTP Problem Details responses. For example, an inaccessible ticket returns `404`; an exhausted weekly allowance returns `429` with `Retry-After`. The JSON and streaming routes share the `classify` allowance. Check your own usage at `/tenants/acme/usage/self?route=classify`.

The gateway does not buffer or store the event stream. Only the approved ticket message goes to the local fake. The operator approval for this example does not authorize sending ticket text or showing partial output from a live provider.
