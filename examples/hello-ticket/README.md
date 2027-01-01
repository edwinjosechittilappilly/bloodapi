# Hello Ticket

A one-route help desk API written in Blood. Send it a ticket title and it gives you a receipt. It doesn't save tickets; this example shows how BloodAPI checks requests and reports mistakes. You don't need a database or an API key.

[![Hello Ticket demo: success and validation error](../../docs/assets/hello-ticket.gif)](#start-the-server)

## Start the server

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64. You'll also need Git and `curl`.

```sh
git clone https://github.com/edwinjosechittilappilly/bloodapi.git
cd bloodapi/examples/hello-ticket
blood pkg fetch
blood --frozen run hello_ticket.main
```

You can copy just this directory instead of keeping the full checkout. Its manifest and lockfile pin BloodAPI. The server prints a URL such as `http://127.0.0.1:53142`. Leave it running and open a second terminal. Replace the URL below with the one your server prints.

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

## Call the API from Blood

With the server still running, run the [Blood client](client.blood) from this example directory. Replace `53142` with the printed port:

```sh
blood --frozen run hello_ticket.client.main -- 53142
```

The client decodes the `201` receipt and the `422` Problem Details into Blood types, then prints the actual replies. It only dials loopback, waits at most two seconds per request, and accepts at most 4 KiB per response. Cleartext and private addresses are enabled for this local demo. An invalid port, unexpected reply, or unreachable server exits nonzero.

Stop the server with `Ctrl+C`. To see how the example works, start with the `Tickets` service in [main.blood](main.blood), then read the [typed HTTP guide](../../docs/core/typed-http.md).
