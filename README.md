
<div align="center">

<h1><img src="docs/assets/banner.svg" alt="BloodAPI" width="340"></h1>

<p><strong>Build web APIs in Blood.</strong><br>
Check JSON requests and replies. Generate OpenAPI 3.1 from the same Blood types.</p>

<p>
  <a href="#quick-start"><strong>Run the ticket API</strong></a> ·
  <a href="#use-it-in-your-own-project">Start your own project</a> ·
  <a href="https://edwinjosechittilappilly.github.io/bloodapi/">Read the docs</a>
</p>

<p>
  <a href="https://github.com/anomalyco/blood/releases/tag/v0.0.29"><img alt="Blood 0.0.29" src="https://img.shields.io/badge/Blood-0.0.29-dc1f3a"></a>
  <a href="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml"><img alt="Blood qualification CI" src="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml/badge.svg"></a>
  <a href="docs/agents/quickstart.md"><img alt="Workflow: Slipway" src="https://img.shields.io/badge/workflow-Slipway-6d28d9"></a>
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-484048"></a>
</p>

</div>

**[Source preview](docs/releases/preview.md)** · Install as a Git-pinned [Blood](https://blood-lang.org/) package. No registry release or production support yet. [What’s verified for Core 1.0?](docs/releases/core-1.0.md)

## Quick start

Send a help-desk ticket and get a receipt back. You don’t need a database, an account, or an API key.

### Start the server

Install [Blood 0.0.29](https://github.com/anomalyco/blood/releases/tag/v0.0.29), Clang 16 or newer, Git, and `curl`.

```sh
git clone https://github.com/edwinjosechittilappilly/bloodapi.git
cd bloodapi/examples/simple-ticket
blood pkg fetch
blood --frozen run simple_ticket.main
```

### Send a ticket

Leave the server running. In a second terminal, set `base` to the address printed after `Listening on`, with no path. The port in this example is only a sample; use the one your server picked.

```sh
base=http://127.0.0.1:53142
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

The server accepts the ticket and replies with `201 Created`:

```json
{"title":"Printer jam","status":"received"}
```

Now send a number instead of a title:

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

BloodAPI returns `422 Unprocessable Content` before the ticket code runs. The `errors` field points to the title:

```json
{"errors":[{"code":"invalid_type","pointer":"/title"}]}
```

Open `/tickets/example` on the same server for a sample receipt, or `/openapi.json` for the contract another app can use to call both routes. Stop the server with `Ctrl+C`.

### Read the code

The [complete example](examples/simple-ticket/main.blood) defines two routes: one returns a sample ticket, and one accepts a new ticket. `bloodapi.serve` runs them and checks their requests and replies.

`0u16` is the port argument. `0` means the operating system picks an available port; `u16` is the number type Blood uses for ports. The server prints the address it chose. Leave the argument out to use port `8080`.

```blood
namespace simple_ticket

@derive(std.Json, std.JsonSchema)
struct TicketInput { title: str }

@derive(std.Json, std.JsonSchema)
struct Ticket { title: str, status: str }

@derive(http.Api)
service Tickets {
    @http.get(path: "/tickets/example")
    fn example() -> Ticket
    @http.post(path: "/tickets", status: 201)
    fn create(input: TicketInput) -> Ticket
}

layer Tickets.Local: Tickets {
    fn example() -> Ticket { Ticket { title: "Printer jam", status: "received" } }
    fn create(input: TicketInput) -> Ticket { Ticket { title: input.title.clone(), status: "received" } }
}

pub fn main() fails { bloodapi.RegistrationError, http.RouteConflict, std.sys.IoError } {
    provide { std.sys.Host, Tickets.Local, Tickets.Http.App } {
        let routes = Tickets.Http.contract()
        bloodapi.serve([bloodapi.get<Ticket>(routes, "example")?, bloodapi.post<TicketInput, Ticket>(routes, "create")?], 0u16)?
    }
}
```

<details>
<summary>Watch the successful and rejected requests</summary>

<p>
  <a href="examples/hello-ticket/README.md"><img src="docs/assets/hello-ticket.gif" width="920" alt="Hello Ticket demo: a text title returns HTTP 201 with a receipt. A numeric title returns HTTP 422 with an invalid_type error at /title."></a>
</p>

The [Hello Ticket walkthrough](examples/hello-ticket/README.md) shows how to wire the HTTP requests and replies yourself and call the API from a standalone Blood client.

</details>

## Use it in your own project

Copy [`main.blood`](examples/simple-ticket/main.blood), [`package.blood`](examples/simple-ticket/package.blood), and [`package.lock`](examples/simple-ticket/package.lock) together into an empty folder outside the clone. From that folder:

```sh
blood --frozen pkg fetch
blood --frozen run simple_ticket.main
```

Change `Tickets.Local.create` to return `"queued"` instead of `"received"` and restart. Set `base` to the new `Listening on` address before repeating the ticket request. It still returns `201`, now with `{"title":"Printer jam","status":"queued"}`.

The example’s manifest pins BloodAPI to a Git commit, so these commands don’t use the library source in the clone. For an existing app, see [how to declare BloodAPI as a dependency](docs/repository-layout.md#use-bloodapi-from-another-repository).

## Full-stack example: Protected Ticket Desk

[Run the Protected Ticket Desk](examples/protected-ticket-desk/README.md) to see what a website can do with BloodAPI. Sign in as a sample support agent, open tickets for two different teams, and see which requests the API accepts or refuses. The app installs BloodAPI as a pinned package and uses a local login service. It needs no real customer data or model credentials.

## Pick an example

![Build a JSON API with Simple Ticket, test tenant access with Protected Ticket Desk, call an MCP queue tool, or replay a signed event in the synthetic inbox.](docs/diagrams/bloodapi-use-cases.svg)

[Simple Ticket](examples/simple-ticket/README.md) · [Protected Ticket Desk](examples/protected-ticket-desk/README.md) · [MCP queue lookup](docs/batteries/mcp.md) · [Signed inbox](examples/support-triage/webhook-inbox/README.md) · [All examples](examples/README.md)

## Why BloodAPI?

BloodAPI is a library you add to a Blood project. It was inspired by [FastAPI](https://fastapi.tiangolo.com/), and it’s independent of the [Blood compiler and standard library](https://github.com/anomalyco/blood). Use [Blood’s HTTP library](https://github.com/anomalyco/blood/blob/v0.0.29/pkg/http/README.md#http11-server) directly if you want to handle requests and replies yourself. Choose BloodAPI when you want to describe what the API accepts and returns in one place, have it checked, and share that description with other developers as OpenAPI 3.1.

### Protected request architecture

![nginx and the Blood app are inside the protected ticket system. The client and Ory are outside. nginx verifies the request with Ory and forwards the verified identity over a private Unix socket. BloodAPI checks tenant and resource access.](docs/diagrams/bloodapi-architecture.svg)

[Run the protected gateway example](docs/core/authorization.md) · [Editable architecture diagram](docs/diagrams/bloodapi-architecture.drawio)

## Features

![One Blood operation definition drives request validation, reply validation, and the generated OpenAPI 3.1 contract.](docs/diagrams/bloodapi-contract.svg)

### Build and share an API

- **Checked requests and replies.** Reject invalid data before your code runs and catch replies that don’t match the API description. [Typed ticket API](examples/support-triage/typed-http/README.md)
- **OpenAPI 3.1.** Share the API contract with other tools. [Generate and run the create-ticket client](examples/support-triage/typed-http/README.md#qualification)
- **Clear errors.** Get the field to fix and a request ID to use when debugging. [Send a bad ticket](examples/hello-ticket/README.md#try-a-mistake)

### Manage access and traffic

- **Health checks and shutdown.** Stop taking new work when the app isn’t ready or is shutting down. [Support export example](examples/support-triage/lifecycle/README.md)
- **Tenant authorization.** Check current grants before reading or changing a synthetic help-desk ticket. [Protected ticket authorization](docs/core/authorization.md)
- **Weekly quotas.** Check your own export usage on one replica and get a reset time when the allowance runs out. [Local quotas and overload](docs/core/limits.md)
- **Metered routing without a model.** Route tickets behind the verified private gateway and charge only admitted work. [Meter a protected ticket decision](docs/core/provider-free.md)
- **Ephemeral export streams.** Send progress and a final result over SSE. A disconnect cancels the export. [Stream a support export](docs/core/streaming.md)
- **Conditional catalog reads.** Revalidate public JSON with ETags and bodyless `304` replies. Protected tickets recheck the current grant and remain `no-store`. [Revalidate a category catalog](docs/core/http-caching.md)

### Try optional tools

- **Synthetic prompts.** Try classifying a ticket without calling a model provider. Get [a JSON result](docs/batteries/prompts.md) or [watch progress as it streams](docs/batteries/prompt-streaming.md).
- **Read-only MCP lookup.** Explore one typed support queue tool behind a trusted edge. [Read a support queue with MCP](docs/batteries/mcp.md)
- **Queue catalog cache.** Try two copies of the API sharing one PostgreSQL database. Both still check who can read a queue and whether it has changed. [Run the synthetic catalog replay](docs/batteries/application-cache.md)
- **Signed webhook replay.** Run a test that delivers the same signed event twice and checks that it creates one local inbox record. It also tests crashes, restore, and retention. [Run the inbox replay](examples/support-triage/webhook-inbox/README.md)

The [Redis quota recovery replay](examples/support-triage/shared-limiter/authority/README.md) and [offline prompt evaluation corpus](examples/support-triage/prompt-evaluation/README.md) are test fixtures. They don’t provide a shared quota for your app or call a model provider.

## Documentation

Start with the [tutorial](docs/tutorial/first-steps.md), then explore [Advanced](docs/advanced.md), [Deployment](docs/deployment.md), [How to / recipes](docs/recipes.md), and [Reference](docs/reference.md). Read the [published guides](https://edwinjosechittilappilly.github.io/bloodapi/) or [search the docs](https://edwinjosechittilappilly.github.io/bloodapi/search/). The [source index](docs/README.md) links to the Markdown files in this repository.

- [Typed HTTP operations](docs/core/typed-http.md): registration, supported schemas, and checked output.
- [Problem Details](docs/core/problem-details.md): structured errors, request IDs, and an ingress replay.
- [Tenant authorization](docs/core/authorization.md): read, list, and update synthetic tickets behind a verified private gateway.
- [Runnable examples by capability](docs/README.md#runnable-examples-by-capability): checked requests, shutdown, protected tickets, weekly quotas, and provider-free decisions.
- [Ticket lifecycle](examples/ticket-lifecycle/README.md): a standalone Blood project showing GET, POST, PUT, PATCH, DELETE, HEAD, and OPTIONS.
- [Compatibility evidence](docs/compatibility/blood-toolchain.md): tested candidates and known gaps.
- [Source preview releases](docs/releases/preview.md): release cadence, qualification, and rollback. See the [changelog](CHANGELOG.md) and [published releases](https://github.com/edwinjosechittilappilly/bloodapi/releases).
- [Release specification](SPEC.md) and [delivery plan](docs/delivery-plan.md): scope and release gates. [Research](research/) explains the planned agent, prompt, and decision integrations.

## Roadmap

Live model integrations, restartable runs, supervised actions, durable webhooks, and shared quotas remain planned. The existing PostgreSQL cache example is limited to named queues in a synthetic, single-primary fixture. See the [delivery plan](docs/delivery-plan.md) and [release specification](SPEC.md) for what each feature still needs.

## Contributing

- [Check the library in your clone](CONTRIBUTING.md#check-your-checkout): fetch the pinned dependencies and check the source you’re editing.
- [Repository layout](docs/repository-layout.md): find the package, tests, examples, and plans.
- [Agent quickstart](docs/agents/quickstart.md): find ready work and its acceptance checks.

Issues and pull requests are welcome. Read the [contributing guide](CONTRIBUTING.md) before opening a PR, and use the [security policy](SECURITY.md) to report vulnerabilities privately.

Licensed under the [Apache License 2.0](LICENSE).
