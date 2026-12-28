# Typed HTTP operations

The [support ticket example](../../examples/support-triage/typed-http/README.md) shows a typed create operation with path, query, header, and JSON body bindings. Its independent generated Python client runs against the same loopback listener described by the emitted OpenAPI document.

## Register and bind

Declare methods and paths on a Blood `@derive(http.Api)` service. Use its `Http.contract()` descriptors with `bloodapi.operation<Input, Output>` to attach compiler-derived DTO schemas and access classification. Pass the registrations to `bloodapi.openapi` and `bloodapi.bind`. The latter checks operation IDs, overlapping paths, schema support and native router compilation before binding. An access classification of `Protected` is rejected; this slice does not provide authentication.

For a matched buffered operation, call `bloodapi.dispatch` with its registration from your `http.Exchange` layer. The adapter checks complete JSON bodies before invoking Blood's generated binder. It validates the serialized success body and forwards the same bytes only if valid. An invalid handler result yields a redacted `500`; it does not roll back side effects already performed by the handler. The ticket example does not persist data.

## Supported scope

The current schema subset includes objects with `properties` and `required`, booleans, strings with optional `minLength`, and integers with optional `minimum`. String lengths count Unicode code points. Unknown schema keywords are rejected at registration. Singleton path, query, and header bindings are checked before the generated Blood binder; header names are case-insensitive. JSON bodies produce stable field locations via JSON Pointer. Transport refusals can occur before this adapter and are not covered by its problem mapping.

Run the [example replay](../../examples/support-triage/typed-http/README.md#replay) for the success and error fixtures. This is not a production deployment profile.
