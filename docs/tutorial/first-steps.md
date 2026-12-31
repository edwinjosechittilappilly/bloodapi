# First steps

Run a small API that accepts a ticket title and returns a receipt. It keeps no data and needs no database or credentials.

## Run the example

Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25), Clang 16 or newer, Git, and curl. From a checkout:

```sh
cd examples/hello-ticket
blood pkg fetch
blood --frozen run hello_ticket.main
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

The complete runnable source is [hello-ticket/main.blood](../../examples/hello-ticket/main.blood). Its service declares a POST route and its response status:

```blood
@derive(http.Api)
service Tickets {
    @http.post(path: "/tickets", status: 201)
    fn create(input: TicketInput) -> Ticket
}
```

`TicketInput` and `Ticket` derive JSON and schema support. The local service returns a `Ticket`; the checked exchange dispatches the request against the registered operation. `bloodapi.bind` checks the registration before opening the listener.

## Try an invalid title

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

The response is `422 Unprocessable Content` with content type `application/problem+json`. Its `errors` array includes:

```json
{"code":"invalid_type","pointer":"/title"}
```

The handler does not receive the invalid input. Stop the server with Ctrl+C. The [example guide](../../examples/hello-ticket/README.md) also shows a Blood client.

Next: [Path, query, header, and body](parameters.md).
