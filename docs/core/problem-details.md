# Problem Details

BloodAPI uses `application/problem+json` for failures from matched buffered operations. The HTTP status matches the `status` member. `type` and field error `code` values are stable; clients should not branch on `title`. For JSON fields, `pointer` is a JSON Pointer. Parameter errors use `in` and `name`.

## Try a failed ticket request

Start the [typed ticket listener](../../examples/support-triage/typed-http/README.md#sample-requests-and-responses), then substitute the printed port:

```sh
curl -i -X POST 'http://127.0.0.1:PORT/tickets/42?priority=2' \
  -H 'Content-Type: application/json' -H 'X-Tenant: demo' \
  -d '{"title":42}'
```

Expect `422 Unprocessable Content`, `Content-Type: application/problem+json`, and `X-Request-Id` matching the body. The ID below is illustrative; the server generates a new one for each request.

```json
{
  "type": "urn:bloodapi:problem:invalid-input",
  "title": "Unprocessable Content",
  "status": 422,
  "errors": [{"code": "invalid_type", "pointer": "/title"}],
  "requestId": "4f8fae65762f48f1917f4248bc530008"
}
```

Malformed JSON returns `400`, unsupported media `415`, and invalid handler output a generic `500`. An invalid reply does not undo a handler's mutations. `failure_reply` maps typed policy outcomes to `401` (with `WWW-Authenticate: Bearer`), `403`, `404`, and `409`. Use the same `NotFound` outcome for a concealed and nonexistent resource. These constructors do not verify identities or persist idempotency records.

## Correlation and ingress

Use `dispatch_correlated` for direct mode: it ignores incoming request IDs. Trusted ingress mode accepts a single lowercase 32-digit hexadecimal ID only after the ingress has replaced the inbound header. In the [nginx replay](../../examples/support-triage/compat/problem_README.md), nginx connects through a Unix socket in a mode-0700 directory. Do not use trusted ingress mode over a TCP listener or a socket reachable by untrusted processes; a Unix socket alone does not establish trust. Deploy the app and proxy with an isolated directory and an authorized operating-system identity. The fixture tests the socket and HTTP mappings under one account, not isolation from a process running as that same account.

An incomplete request can time out without any HTTP response. The tested nginx builds closed both slow-upload cases; this profile does not claim a `408` reply. Native parser errors on an unproxied Blood listener remain outside the correlated app contract. If the local random service fails before an ID exists, the app returns a generic `500` without inventing an ID.
