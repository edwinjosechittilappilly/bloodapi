# Hello Ticket

A one-route help desk API written in Blood. Send it a ticket title and it gives you a receipt. It doesn't save tickets; this example shows how BloodAPI checks requests and reports mistakes. You don't need a database or an API key.

[![Hello Ticket demo: success and validation error](../../docs/assets/hello-ticket.gif)](#start-the-server)

## Start the server

Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25) and Clang 16 or newer. You'll also need Git and `curl`. Clone BloodAPI and run these commands from the repository root:

```sh
demo=$(mktemp -d)
cp ./*.blood package.lock "$demo/"
cp examples/hello-ticket/main.blood "$demo/hello_ticket.blood"
cd "$demo"
blood --frozen pkg fetch
blood --frozen build hello_ticket.main -o hello-ticket
./hello-ticket
```

The copy lets you build the example without writing generated files into the checkout. The server prints a URL such as `http://127.0.0.1:53142`. Leave it running and open a second terminal. Replace the URL below with the one your server prints.

## Send a ticket

```sh
base=http://127.0.0.1:53142
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

Expect `201 Created` and this JSON:

```json
{"title":"Printer jam","status":"received"}
```

## Try a mistake

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

Expect `422 Unprocessable Content`, with `Content-Type: application/problem+json`. The `errors` field tells you what to fix:

```json
{"errors":[{"code":"invalid_type","pointer":"/title"}]}
```

Stop the server with `Ctrl+C`. To see how the example works, start with the `Tickets` service in [main.blood](main.blood), then read the [typed HTTP guide](../../docs/core/typed-http.md).
