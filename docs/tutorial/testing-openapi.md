# Testing and OpenAPI

Run the [ticket lifecycle replay](../../examples/ticket-lifecycle/README.md#run-independently) to exercise create, read, update, and delete requests along with failure paths. It starts and stops a local listener and needs Blood 0.0.28, Clang, Git, curl, jq, and Perl.

```sh
cd examples/ticket-lifecycle
blood pkg fetch
./replay.sh
```

The replay checks that a bad typed title returns 422 and does not create a ticket. It also checks that rejected updates leave the existing ticket unchanged. The example is an in-memory, single-ticket demonstration, not a production store.

## OpenAPI

The [typed support ticket example](../../examples/support-triage/typed-http/main.blood) calls `bloodapi.openapi` with the same operations used to bind its listener. It prints the document on startup. The [qualification instructions](../../examples/support-triage/typed-http/README.md#qualification) generate a Blood client from that document and use an independent schema validator against real `201` and `422` responses.

For supported schema shapes and registration limits, see [Typed HTTP operations](../core/typed-http.md).
