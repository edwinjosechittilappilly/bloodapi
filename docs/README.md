# BloodAPI

Build typed HTTP APIs in [Blood](https://blood-lang.org/) with checked JSON and an OpenAPI contract.

**Source preview · Blood v0.0.25.** Independent of the [Blood project](https://github.com/anomalyco/blood); not a published package or production deployment.

<a name="get-started"></a>
<a name="terminal"></a>

## Run it

Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25), Clang 16 or newer, Git, and `curl`. Hello Ticket needs no database or API key.

```sh
git clone https://github.com/edwinjosechittilappilly/bloodapi.git
cd bloodapi/examples/hello-ticket
blood pkg fetch
blood --frozen run hello_ticket.main
```

Keep the server running. Copy its printed URL into a second terminal.

## Try a request

```sh
base=http://127.0.0.1:53142 # replace with the URL printed by the server
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

`201 Created`: `{"title":"Printer jam","status":"received"}`

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

`422 Unprocessable Content` (`application/problem+json`): `{"errors":[{"code":"invalid_type","pointer":"/title"}]}` is the relevant part of the response. Stop the server with `Ctrl+C`.

<a name="read-by-task"></a>

## Core guides

- [Hello Ticket](../examples/hello-ticket/README.md): run the example and its Blood client.
- [Ticket lifecycle](../examples/ticket-lifecycle/README.md): create, read, update, and delete a ticket; inspect HEAD and OPTIONS.
- [Typed HTTP operations](core/typed-http.md): registration, bindings, and checked replies.
- [Problem Details](core/problem-details.md): validation failures and request IDs.
- [Application lifecycle](core/lifecycle.md): health, readiness, and drain.
- [Authenticated ingress replay](../examples/support-triage/auth-edge/README.md): real token renewal and revocation. Tenant authorization is not implemented in this fixture.

## When to use BloodAPI

[Blood HTTP](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/README.md#http11-server) already routes requests and derives typed clients. Use it directly when you want to decide how each handler exchanges data. BloodAPI uses those routes and adds a contract you can hand to another team: typed OpenAPI 3.1, checked JSON replies, and errors that point to the invalid field.

The planned core lets an API like a [help desk's ticket service](https://developer.zendesk.com/api-reference/ticketing/tickets/tickets/) enforce tenant permissions and weekly usage quotas before its handlers run. Optional prompt and agent endpoints can reuse typed inputs and application policy. An MCP queue lookup needs its own transport checks and still sees only the caller's tenant, just like a REST lookup. Inbound [webhooks](https://docs.stripe.com/webhooks/best-practices) instead verify a signature over the original request body and handle redelivery. See the [support triage examples and planned scenarios](../examples/support-triage/README.md).

<a name="agent"></a>

## Project

[Agent quickstart](agents/quickstart.md) · [Repository layout](repository-layout.md) · [Delivery plan](delivery-plan.md)

[Compatibility evidence](compatibility/blood-toolchain.md) · [Source preview releases](releases/preview.md) · [Release specification](../SPEC.md) · [Research](../research/)
