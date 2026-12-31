# Path, query, header, and body

The [typed support ticket source](../../examples/support-triage/typed-http/main.blood) takes a ticket ID from the path, a priority from the query, a tenant label from a header, and a title from JSON. The label is synthetic; this example does not authenticate tenants or save tickets.

## Start the server

From a checkout with the [pinned Blood compiler](../releases/preview.md#inspect-a-candidate-without-changing-it), Clang, Git, and curl installed:

```sh
cd examples/support-triage/typed-http
blood pkg fetch
blood --frozen run support_triage.main
```

Use the printed port in a second terminal:

```sh
base=http://127.0.0.1:53142 # replace with the printed port
curl -i "$base/tickets/42?priority=2" \
  -H 'Content-Type: application/json' -H 'X-Tenant: demo' \
  -d '{"title":"Printer jam"}'
```

The response is `201 Created`:

```json
{"id":42,"title":"Printer jam","priority":2,"tenant":"demo"}
```

## Path and query

The route contains `{id}`. Blood binds it to the `id: u64` parameter. `@http.query_params` names the query parameter for `priority: u64`.

```blood
@http.post(path: "/tickets/{id}", status: 201)
@http.query_params(priority: "priority")
@http.headers(tenant: "X-Tenant")
fn create(id: u64, priority: u64, tenant: str, input: TicketInput) -> Ticket
```

## Header and body

`@http.headers` binds `X-Tenant` to `tenant`. Header names are case-insensitive. The remaining `TicketInput` argument comes from the JSON body; its `title` field is a string.

```sh
curl -i "$base/tickets/42?priority=2" \
  -H 'Content-Type: application/json' -H 'X-Tenant: demo' \
  -d '{"title":42}'
```

This returns `422 Unprocessable Content`, with `invalid_type` and pointer `/title` in the problem's `errors` array. The [example guide](../../examples/support-triage/typed-http/README.md#sample-requests-and-responses) shows the full problem response. Stop the server with Ctrl+C.

Next: [Response models and status](responses.md).
