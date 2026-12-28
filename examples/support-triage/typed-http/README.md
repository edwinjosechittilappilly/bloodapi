# Typed support tickets

A support integration sends a ticket ID in the path, priority in the query, the synthetic tenant label in a header, and a title in JSON. BloodAPI describes those bindings in OpenAPI 3.1. This example is a loopback demonstration: it does not persist tickets or authenticate tenants.

## Replay

Install the [compatibility prerequisites](../compat/README.md) and `uv`. From the repository root, run:

```sh
cd examples/support-triage/compat
python3 qualify.py
```

The replay builds the example in a clean directory, checks the wire responses below, independently validates the emitted OpenAPI document, and generates and runs the Python client against the live listener. Expect `PASS independent OpenAPI validator and generated Python client over loopback`.

## Sample requests and responses

With Blood v0.0.25 and Clang on your path, start the listener from a clean workspace. Run this from the repository root:

```sh
work=$(mktemp -d)
cp package.blood package.lock registry.blood parameters.blood input.blood reply.blood dispatch.blood openapi.blood problem.blood "$work/"
cp examples/support-triage/typed-http/main.blood "$work/"
(cd "$work" && blood --frozen pkg fetch && blood --frozen build support_triage.main -o triage && ./triage)
```

Replace `PORT` with the printed loopback port. Stop the listener with Ctrl-C and remove the temporary workspace when done.

```sh
curl -i -X POST 'http://127.0.0.1:PORT/tickets/42?priority=2' \
  -H 'Content-Type: application/json' -H 'X-Tenant: demo' \
  -d '{"title":"Printer jam"}'
```

`201 Created` · `application/json`

```json
{"id":42,"title":"Printer jam","priority":2,"tenant":"demo"}
```

Send `{"title":42}` with the same headers and path to exercise a validation error. The invalid body does not reach the ticket handler.

`422 Unprocessable Content` · `application/problem+json`

```json
{"type":"urn:bloodapi:problem:invalid-input","title":"Unprocessable Content","status":422,"errors":[{"code":"invalid_type","pointer":"/title"}],"requestId":"4f8fae65762f48f1917f4248bc530008"}
```

The example request ID is illustrative. Its actual value matches `X-Request-Id` on the response. See the [typed HTTP guide](../../../docs/core/typed-http.md) and [Problem Details guide](../../../docs/core/problem-details.md).
