# Typed ticket candidate probe

To run the typed subset, install the [pinned Blood compiler](README.md), Git, and `lsof`. Use Clang 16+ on Linux x86-64, upstream Clang 18+ on AArch64, or Apple Clang 17+ on macOS arm64. From this directory:

```sh
(
  set -e
  work=$(mktemp -d)
  trap 'rm -r "$work"' EXIT
  blood pkg fetch
  blood --frozen build triage_typed.main -o "$work/listener"
  blood --frozen run triage_typed_check.main -- "$work/listener"
)
```

The disposable listener prints contract metadata and real wire, service-entry, and socket observations. Nonzero exit reports a harness failure. `UNQUALIFIED` marks unmet capability targets, not a compatibility pass.

## Observations: macOS arm64, Blood 0.0.25

Archive SHA-256: `d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566`. The generated OpenAPI document includes the POST path and 201 description but omits the parameter bindings, request and response schemas, and error responses. `Tickets.Http.contract().endpoints` retains an endpoint descriptor with operation, path, status, response type and parameter descriptors (name, wire name, type and requiredness); the fixture prints these. Upstream `EndpointContract`/`ParamContract` also carry location and errors, but `ApiContract.openapi()` projects descriptors to summary rows, discarding them. A metadata adapter can start from this descriptor rather than a second route declaration; complete schema, validation and error fidelity remain unqualified.

A valid request returned 201 with the bound path id, query, header and JSON body; the probe compares these against the emitted endpoint and parameter descriptors, not against an OpenAPI schema. Malformed `{bad` returned 422, not the 400 target; well-formed `{"title":7}` returned 422. Their error details differ. A documented `http.Exchange` wrapper around `http.Exchange.FromApp` rejects a synthetic denied identity and an exhausted one-request quota in `check_head`, before the generated App invokes the service. The quota identity's first request returned 201; its next returned 429. Denial returned 403, and the service-entry counter did not advance for denial, exhausted quota, malformed JSON or type-invalid input. A valid request after each returned 201. These synthetic identities do not verify credentials or real quota storage.

The fixture declares `std.JsonSchema` for `TicketResult`, including `title.minLength: 1`, and prints that fragment separately. The generated OpenAPI omits it. The native dispatcher sent a Blood-valid empty title as a 201 response, which fails that declared schema fragment. This qualifies neither schema generation nor response validation; an adapter must connect both explicitly.

The real listener returned `HTTP/1.1 400 Bad Request` with `Bad Request\n` and connection close for a malformed header. For reservation cleanup, the wrapper reserves one slot in `check_head` and releases it from `on_close` keyed by request ID. Two complete requests acquired it successively. A request with `Expect: 100-continue` acquired it, sent a partial body and disconnected; `lsof` confirmed that the server-side socket closed, then after a separate completed request reacquisition returned 429 `reservation busy`. This directly demonstrates that this hook-based reservation was not released on mid-body disconnect. Blood's `Exchange.on_close` documentation explicitly excludes that case; a different cleanup seam or upstream change is required.

For drain, the client establishes an idle connection and `lsof` confirms a matching established descriptor in the listener process. A partial-body connection keeps the reactor occupied while a control request initiates drain. The first request on the accepted idle socket after the `DRAIN` marker returned 201 with `Connection: close`. A readiness signal or native drain alone does not close application admission. Linux remains untested by these local observations.
