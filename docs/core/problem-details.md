# Problem Details

## Try a failed ticket request

Start [Hello Ticket](../../examples/hello-ticket/README.md#start-the-server), then replace the port below with its printed port:

```sh
curl -i http://127.0.0.1:53142/tickets -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

The response is `422 Unprocessable Content` with `Content-Type: application/problem+json`. Its errors include:

```json
{"errors":[{"code":"invalid_type","pointer":"/title"}]}
```

For matched buffered operations, the HTTP status matches the problem's `status`. The `type` and error `code` values are stable; do not branch on `title`. JSON fields use a JSON Pointer `pointer`; parameter errors use `in` and `name`.

Malformed JSON returns `400`, unsupported media `415`, and invalid handler output a generic `500`. An invalid reply does not undo handler mutations. `failure_reply` maps typed policy outcomes to `401` (with `WWW-Authenticate: Bearer`), `403`, `404`, and `409`. Use the same `NotFound` outcome for concealed and nonexistent resources. These constructors do not verify identities or persist idempotency records.

## Correlation and ingress

`dispatch_correlated` in direct mode ignores incoming request IDs. Trusted ingress mode accepts one lowercase 32-digit hexadecimal ID only after ingress has replaced the inbound header. The [nginx replay](../../examples/support-triage/compat/problem_README.md) uses a Unix socket in a mode-0700 directory. Do not enable trusted ingress over TCP or a socket reachable by untrusted processes: a Unix socket alone does not establish trust. Isolate the directory and operating-system identity. The fixture tests mappings under one account, not isolation from processes running as that account.

An incomplete request may time out without an HTTP response. The tested nginx builds closed both slow-upload cases; this profile does not claim a `408` reply. Native parser errors on an unproxied Blood listener are outside the correlated app contract. If the local random service fails before an ID exists, the app returns a generic `500` without inventing one.
