# Simple Ticket API

The [complete server](main.blood) uses `bloodapi.get`, `bloodapi.post`, and `bloodapi.serve`. It serves a sample ticket and accepts a title. BloodAPI checks the JSON and provides an OpenAPI contract. The app does not save tickets.

## Run it

With [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64, plus Git and curl, run this from the example directory:

```sh
blood pkg fetch
blood --frozen run simple_ticket.main
```

The manifest and lockfile install BloodAPI as a pinned Git dependency, so the example can also run after being copied out of the checkout. Leave the server running and use its printed URL in another terminal:

```sh
base=http://127.0.0.1:53142
curl -i "$base/tickets/example"
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Network down"}'
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
curl -sS "$base/openapi.json"
```

The responses are `200`, `201`, `422`, and `200` respectively. The `201` returns `{"title":"Network down","status":"received"}`. The `422` is Problem Details with `invalid_type` at `/title`. The last request returns the OpenAPI 3.1 document for the GET and POST operations. Stop the server with Ctrl+C.

Use `serve` for the public buffered JSON routes of the same derived app that supplied the named operations. For custom exchanges or to call an endpoint from a Blood client, see the original [Hello Ticket example](../hello-ticket/README.md).
