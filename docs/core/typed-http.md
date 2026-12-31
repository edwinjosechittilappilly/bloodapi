# Typed HTTP operations

Run [Hello Ticket](../../examples/hello-ticket/README.md#start-the-server), then send a request to its printed URL:

```sh
curl -i http://127.0.0.1:53142/tickets -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

Replace the port with the printed port. A valid request returns `201 Created` and `{"title":"Printer jam","status":"received"}`; `{"title":42}` returns `422` with an `invalid_type` error at `/title`.

## Register and bind

Declare methods and paths on a Blood `@derive(http.Api)` service. Attach compiler-derived DTO schemas and access classification with `bloodapi.operation<Input, Output>` and its `Http.contract()` descriptors. Pass the same registrations to `bloodapi.openapi` and `bloodapi.bind`. Binding checks operation IDs, overlapping paths, schema support, and compiled native routes before opening a listener. Protected operations and optional JSON request bodies are rejected during registration.

For a matched buffered operation, call `bloodapi.dispatch` from your `http.Exchange` layer. It checks the resolved route and body, then Blood's generated binder decodes the buffered bytes again on Blood v0.0.28. The adapter validates serialized output and forwards only the declared JSON success status. Invalid or undeclared output produces a redacted `500` but does not roll back side effects. Hello Ticket does not persist data.

## Supported scope

Schemas support objects with `properties` and `required`, booleans, strings with optional `minLength`, and integers with optional `minimum`. Lengths count Unicode code points; unknown schema keywords are rejected at registration. Singleton path, query, and header bindings are checked before Blood's binder; header names are case-insensitive. JSON body errors use JSON Pointer locations. Transport refusals can occur before the adapter and are outside its problem mapping.

For path, query, and header bindings, see the [typed ticket example](../../examples/support-triage/typed-http/README.md#run). Its [qualification replay](../../examples/support-triage/typed-http/README.md#qualification) generates a Blood client from OpenAPI and validates actual `201` and `422` replies. This is not a production deployment profile.
