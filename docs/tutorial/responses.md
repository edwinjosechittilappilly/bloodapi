# Response models and status

A response type describes the JSON a handler returns. In [Hello Ticket](../../examples/hello-ticket/main.blood), `Ticket` contains `title` and `status`, and the POST route declares status 201. BloodAPI validates serialized output against the registered schema and forwards the declared success status.

Start the server as described in [First steps](first-steps.md), then send:

```sh
base=http://127.0.0.1:53142 # replace with the printed URL
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

The status is `201 Created` and the body is:

```json
{"title":"Printer jam","status":"received"}
```

An invalid or undeclared output returns a redacted `500`; it does not undo handler side effects. Declared success statuses are 200 through 299 except 204 and 205. The [ticket lifecycle example](../../examples/ticket-lifecycle/README.md) therefore uses a typed `200` JSON receipt for DELETE.

Next: [Errors](errors.md).
