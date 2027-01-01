# First steps

Run a small API that accepts a ticket title and returns a receipt. It keeps no data and needs no database or credentials.

## Run the example

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64, plus Git and curl. From a checkout:

```sh
cd examples/simple-ticket
blood pkg fetch
blood --frozen run simple_ticket.main
```

The server prints its loopback URL. Leave it running and use that URL in another terminal:

```sh
base=http://127.0.0.1:53142 # replace with the printed URL
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

The response has status `201 Created` and this body:

```json
{"title":"Printer jam","status":"received"}
```

## Read the code

The complete runnable source is [simple-ticket/main.blood](../../examples/simple-ticket/main.blood). The native `@http.post` annotation declares the path and success status:

```blood
@derive(http.Api)
service Tickets {
    @http.post(path: "/tickets", status: 201)
    fn create(input: TicketInput) -> Ticket
}
```

`TicketInput` and `Ticket` derive JSON and schema support. The local service returns a `Ticket`. Pass each operation to `bloodapi.serve` with the derived HTTP app. It verifies the registered routes, then runs the checked server and exposes the same contract at `/openapi.json`.

```sh
curl -sS "$base/tickets/example"
curl -sS "$base/openapi.json"
```

## Try an invalid title

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

The response is `422 Unprocessable Content` with content type `application/problem+json`. Its `errors` array includes:

```json
{"code":"invalid_type","pointer":"/title"}
```

The handler does not receive the invalid input. Stop the server with Ctrl+C. The original [Hello Ticket example](../../examples/hello-ticket/README.md) shows how to wire the exchange explicitly and call it from a Blood client.

Next: [Path, query, header, and body](parameters.md).
