
<div align="center">

<h1><img src="docs/assets/banner.svg" alt="BloodAPI" width="420"></h1>

<p>FastAPI-inspired typed HTTP for Blood. <a href="SPEC.md">Source preview</a>.</p>

<p>
  <a href="#quick-start"><strong>Quick start</strong></a> ·
  <a href="#features">Features</a> ·
  <a href="https://edwinjosechittilappilly.github.io/bloodapi/">Docs</a> ·
  <a href="examples/protected-ticket-desk/README.md">Ticket Desk</a>
</p>

<p>
  <a href="https://github.com/anomalyco/blood/releases/tag/v0.0.28"><img alt="Blood 0.0.28" src="https://img.shields.io/badge/Blood-0.0.28-dc1f3a"></a>
  <a href="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml"><img alt="Blood qualification CI" src="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-484048"></a>
</p>

</div>

BloodAPI helps you build web APIs in [Blood](https://blood-lang.org/). Define what an endpoint accepts and returns once. BloodAPI checks the data and uses the same definition for OpenAPI. It is independent of the [Blood compiler and standard library](https://github.com/anomalyco/blood).

## Quick start

Here is the complete [Simple Ticket API](examples/simple-ticket/main.blood). Declare routes in a Blood service, then hand the typed operations to `bloodapi.serve`. BloodAPI installs the checked dispatcher and serves the generated OpenAPI document. The example needs no database, accounts, or API keys.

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

Install [Blood 0.0.28](https://github.com/anomalyco/blood/releases/tag/v0.0.28), Clang 16 or newer, Git, and `curl`. The [example manifest](examples/simple-ticket/package.blood) pins BloodAPI as a Git dependency.

```sh
git clone https://github.com/edwinjosechittilappilly/bloodapi.git
cd bloodapi/examples/simple-ticket
blood pkg fetch
blood --frozen run simple_ticket.main
```

In another terminal, set `base` to the URL printed by the server:

```sh
base=http://127.0.0.1:53142
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

`201 Created`, with this JSON body:

```json
{"title":"Printer jam","status":"received"}
```

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

`422 Unprocessable Content`, with `Content-Type: application/problem+json`. The `errors` field points to the invalid title:

```json
{"errors":[{"code":"invalid_type","pointer":"/title"}]}
```

`GET /tickets/example` returns the sample receipt with `200 OK`. Open `GET /openapi.json` to inspect both operations. Stop the server with `Ctrl+C`.

The original [Hello Ticket walkthrough](examples/hello-ticket/README.md) shows the explicit exchange wiring and a standalone Blood client.

<p align="center">
  <a href="examples/hello-ticket/README.md"><img src="docs/assets/hello-ticket.gif" width="920" alt="Hello Ticket demo: a text title returns HTTP 201 with a receipt. A numeric title returns HTTP 422 with an invalid_type error at /title."></a>
</p>

## Why BloodAPI?

[Blood's `pkg/http`](https://github.com/anomalyco/blood/blob/v0.0.28/pkg/http/README.md#http11-server) already gives you routing, typed Blood clients, and streaming. Use it directly when you want control over the HTTP exchange. Choose BloodAPI when other teams or tools depend on the API: it checks incoming data and outgoing JSON against the same contract it publishes as OpenAPI 3.1, and gives callers consistent errors with request IDs.

For a help desk, a bad ticket title is rejected before your handler runs. [Hello Ticket shows the error](examples/hello-ticket/README.md#try-a-mistake); the [typed ticket replay](examples/support-triage/typed-http/README.md#qualification) generates a client from the OpenAPI contract.

### Protected request architecture

![nginx and the Blood app are inside the protected ticket system. The client and Ory are outside. nginx verifies the request with Ory and forwards the verified identity over a private Unix socket. BloodAPI checks tenant and resource access.](docs/diagrams/bloodapi-architecture.svg)

[Run the protected gateway example](docs/core/authorization.md) · [Editable architecture diagram](docs/diagrams/bloodapi-architecture.drawio)

## Features

![One Blood operation definition drives request validation, reply validation, and the generated OpenAPI 3.1 contract.](docs/diagrams/bloodapi-contract.svg)

- **Checked requests and replies.** Reject a bad ticket before the handler runs and catch replies that do not match the contract. [Typed ticket API](examples/support-triage/typed-http/README.md)
- **OpenAPI 3.1.** Share the API contract with other tools. [Generate and run the create-ticket client](examples/support-triage/typed-http/README.md#qualification)
- **Clear errors.** Get the field to fix and a request ID to use when debugging. [Send a bad ticket](examples/hello-ticket/README.md#try-a-mistake)
- **Health checks and shutdown.** Stop admitting new work when an app is unready or draining. [Support export example](examples/support-triage/lifecycle/README.md)
- **Tenant authorization.** Check current grants before reading or changing a synthetic help-desk ticket. [Protected ticket authorization](docs/core/authorization.md)
- **Weekly quotas.** Check your own export usage on one replica and get a reset time when the allowance runs out. [Local quotas and overload](docs/core/limits.md)
- **Metered routing without a model.** Route tickets behind the verified private gateway and charge only admitted work. [Meter a protected ticket decision](docs/core/provider-free.md)
- **Ephemeral export streams.** Send progress and a final result over SSE. A disconnect cancels the export. [Stream a support export](docs/core/streaming.md)
- **Conditional catalog reads.** Revalidate public JSON with ETags and bodyless `304` replies. Protected tickets recheck the current grant and remain `no-store`. [Revalidate a category catalog](docs/core/http-caching.md)
- **Synthetic prompts.** Try strict classification and review outcomes without a model provider. Use [JSON](docs/batteries/prompts.md) or [stream provisional text and a validated final result](docs/batteries/prompt-streaming.md).
- **Read-only MCP lookup.** Explore one typed support queue tool behind a trusted edge. [Read a support queue with MCP](docs/batteries/mcp.md)
- **Optional queue catalog cache.** Run two replicas on one PostgreSQL primary and see a named queue update without serving a stale fill. [Run the synthetic catalog replay](docs/batteries/application-cache.md)

**Status:** source preview on Blood v0.0.28. No published package or production support yet. Hello Ticket needs no accounts or credentials. The protected examples use separate private fixtures; the issuer replay creates its own synthetic credentials.

## Pick an example

![Build a JSON API with Simple Ticket, test tenant access with Protected Ticket Desk, or call a typed tool with the MCP queue lookup.](docs/diagrams/bloodapi-use-cases.svg)

[Simple Ticket](examples/simple-ticket/README.md) · [Protected Ticket Desk](examples/protected-ticket-desk/README.md) · [MCP queue lookup](docs/batteries/mcp.md)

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

The provider-free Core preview covers tenant authorization, local quotas, routing, ephemeral export streams, and conditional catalog reads. The cache replay checks that public data revalidates and that a shared proxy does not reuse tenant tickets or streams.

The JSON and streaming prompt examples use a synthetic provider. The optional queue catalog cache is limited to a synthetic single-primary fixture. Live model integrations, restartable runs, supervised actions, retryable webhooks, and shared quotas remain planned. A basic service needs no database, Redis, or model. See the [support triage scenarios](examples/support-triage/README.md) and [release specification](SPEC.md) for their acceptance checks.

## Full-stack example: Protected Ticket Desk

The [Protected Ticket Desk](examples/protected-ticket-desk/README.md) serves a browser UI from Blood, with BloodAPI installed as a pinned package. Sign in with a synthetic identity, compare the same ticket ID across two tenants, and inspect the actual responses for validation, routing, and weekly quotas. The example uses a real local issuer and gateway. It needs no real customer data or model credentials.

## Contributing

- [Repository layout](docs/repository-layout.md): where the package, tests, examples, and plans live.
- [Agent quickstart](docs/agents/quickstart.md): locate the next ready task and its acceptance checks before editing.

Issues and pull requests are welcome. Read the [contributing guide](CONTRIBUTING.md) before opening a PR, and use the [security policy](SECURITY.md) to report vulnerabilities privately.

Licensed under the [Apache License 2.0](LICENSE).
