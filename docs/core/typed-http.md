# Typed HTTP operations

The [support ticket example](../../examples/support-triage/typed-http/README.md) shows a typed create operation with path, query, header, and JSON body bindings. The qualification replay generates a Blood client from the listener's OpenAPI document and independently validates the client's actual `201` and `422` replies against that document.

## Register and bind

Declare methods and paths on a Blood `@derive(http.Api)` service. Use its `Http.contract()` descriptors with `bloodapi.operation<Input, Output>` to attach compiler-derived DTO schemas and access classification. Pass the same registrations to `bloodapi.openapi` and `bloodapi.bind`. Binding checks operation IDs, overlapping paths, schema support, and whether compiled native routes match the declarations before opening a listener. `Protected` operations and optional JSON request bodies are rejected during registration.

For a matched buffered operation, call `bloodapi.dispatch` with its registration from your `http.Exchange` layer. The adapter verifies the resolved method and route pattern, checks the request body, then lets Blood's generated binder convert those same buffered request bytes into typed arguments. The binder performs a second decode on Blood v0.0.25. The adapter forwards only the declared JSON success status and validates its serialized bytes before emission. An invalid or undeclared handler output yields a redacted `500`; it does not roll back side effects. The ticket example does not persist data.

## Supported scope

The current schema subset includes objects with `properties` and `required`, booleans, strings with optional `minLength`, and integers with optional `minimum`. String lengths count Unicode code points. Unknown schema keywords are rejected at registration. Singleton path, query, and header bindings are checked before the generated Blood binder; header names are case-insensitive. JSON bodies produce stable field locations via JSON Pointer. Transport refusals can occur before this adapter and are not covered by its problem mapping.

[Run the standalone example](../../examples/support-triage/typed-http/README.md#run) to try valid and invalid requests. For OpenAPI and generated-client checks against the current library source, see [qualification](../../examples/support-triage/typed-http/README.md#qualification). This is not a production deployment profile.
