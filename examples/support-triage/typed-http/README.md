# Typed support tickets

A support integration sends a ticket ID in the path, priority in the query, the synthetic tenant label in a header, and a title in JSON. BloodAPI describes those bindings in OpenAPI 3.1. This example is a loopback demonstration: it does not persist tickets or authenticate tenants.

## Run

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Clang 16+ on Linux x86-64, upstream Clang 18+ on AArch64, or Apple Clang 17+ on macOS arm64, plus Git and `curl`. Run from this directory, or copy the directory and run from the copy. The manifest and lockfile pin BloodAPI.

```sh
blood pkg fetch
blood --frozen run support_triage.main
```

Replace `PORT` with the printed loopback port. Stop the listener with Ctrl+C when done.

## Sample requests and responses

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

The example request ID is illustrative. Its actual value matches `X-Request-Id` on the response.

## Read a ticket and inspect its headers

```sh
base=http://127.0.0.1:PORT
curl -i "$base/tickets/42"            # GET: 200 and the sample JSON ticket
curl -I "$base/tickets/42"            # HEAD: 200 with headers, no response body
curl -i -X OPTIONS "$base/tickets/42" # 405 with Allow: GET, HEAD, POST
curl -i -X PUT "$base/tickets/42"     # 405: this read/create example does not update tickets
```

`GET` returns `{"id":42,"title":"Sample ticket","priority":1,"tenant":"example"}`. It reads a fixed fixture, not a ticket saved by `POST`. `HEAD` is useful when you only need response metadata. This route does not enable CORS; see the [lifecycle example](../lifecycle/README.md) for browser preflight with `OPTIONS`.

See the [typed HTTP guide](../../../docs/core/typed-http.md) and [Problem Details guide](../../../docs/core/problem-details.md).

## Qualification

The [compatibility harness](../compat/README.md) builds this example against the current BloodAPI checkout and verifies the emitted contract. To run just the native client and contract checks, install `jq` and `unzip`. Linux x86-64 also needs the `musl` runtime for the pinned validator. From this directory:

```sh
(
  set -e
  work=$(mktemp -d)
  trap 'rm -r "$work"' EXIT
  blood pkg fetch
  blood --frozen build support_triage.main -o "$work/listener"
  sh native-oracle/replay.sh "$work/listener"
)
```

The replay starts a fresh listener, generates and compiles a Blood client from its original OpenAPI document, and decodes a real `201` receipt and a real `422` problem. The pinned [Sourcemeta JSON Schema CLI](https://github.com/sourcemeta/jsonschema/releases/tag/v17.3.4) validates that same document and both raw response bodies. The probe also checks that the generator rejects an unsupported schema without emitting incomplete source.

This is a qualification tool for the ticket contract, not a general OpenAPI generator. It supports the required path, query, header, and JSON shapes used by this example. The independent validator checks JSON Schema constraints that are separate from the generated Blood DTOs.
