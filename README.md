
<div align="center">

<h1><img src="docs/assets/banner.svg" alt="BloodAPI" width="480"></h1>

<p><strong>Build web APIs in Blood.</strong><br>
Check JSON requests and replies. Generate OpenAPI 3.1 from the same Blood types.</p>

<p>
  <a href="#quick-start"><strong>Run the ticket API</strong></a> ·
  <a href="#use-it-in-your-own-project">Start your own project</a> ·
  <a href="#example-apps">Browse example apps</a> ·
  <a href="https://edwinjosechittilappilly.github.io/bloodapi/">Read the docs</a>
</p>

<p>
  <a href="https://github.com/anomalyco/blood/releases/tag/v0.0.30"><img alt="Blood 0.0.30" src="https://img.shields.io/badge/Blood-0.0.30-dc1f3a"></a>
  <a href="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml"><img alt="Blood qualification CI" src="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml/badge.svg"></a>
  <a href="docs/agents/quickstart.md"><img alt="Workflow: Slipway" src="https://img.shields.io/badge/workflow-Slipway-6d28d9"></a>
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-484048"></a>
</p>

</div>

**[Source preview](docs/releases/preview.md)** · Install as a Git-pinned [Blood](https://blood-lang.org/) package. No registry release or production support yet. [What’s verified for Core 1.0?](docs/releases/core-1.0.md)

## Quick start

Send a help-desk ticket and get a receipt back. You don’t need a database, an account, or an API key.

### Start the server

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), plus Git and `curl`. Use Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64.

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

`0u16` lets the OS pick a free port so the example can start even if `8080` is busy. Use the printed address, or omit the port argument to use `8080`.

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

<a name="full-stack-example-protected-ticket-desk"></a>
<a name="pick-an-example"></a>

## Example apps

| App | What to try |
| --- | --- |
| [Catalog Browser](examples/catalog-browser/README.md) | Browse public listings. Repeat a request with its ETag and see when the server sends `304` instead of the data. |
| [Library Holds](examples/library-holds/README.md) | Request a sample book pickup. Try a valid form and a rejected request. |
| [Protected Ticket Desk](examples/protected-ticket-desk/README.md) | Sign in with either sample agent and compare team access. As `agent-demo`, evaluate `t-17` twice to hit the weekly quota. |

Catalog Browser and Library Holds are separate Blood projects. Blood renders their pages and handles the requests; they need no frontend JavaScript, database, or account. The Protected Ticket Desk has its own sign-in setup.

![Six runnable examples: accept a ticket with Simple Ticket, revalidate a catalog with Catalog Browser, request a pickup with Library Holds, keep teams separate with Protected Ticket Desk, look up a queue with MCP, or retry a signed update in the synthetic inbox.](docs/diagrams/bloodapi-use-cases.svg)

[Simple Ticket](examples/simple-ticket/README.md) · [MCP queue lookup](docs/batteries/mcp.md) · [Signed inbox](docs/batteries/webhook-ingestion.md) · [All examples](examples/README.md)

## Why BloodAPI?

BloodAPI is a library you add to a Blood project. It was inspired by [FastAPI](https://fastapi.tiangolo.com/), and it’s independent of the [Blood compiler and standard library](https://github.com/anomalyco/blood). Use [Blood’s HTTP library](https://github.com/anomalyco/blood/blob/v0.0.30/pkg/http/README.md#http11-server) directly if you want to handle requests and replies yourself. Choose BloodAPI when you want to describe what the API accepts and returns in one place, have it checked, and share that description with other developers as OpenAPI 3.1.

### Protected request architecture

![An HTTP client sends a bearer token to nginx. nginx checks the token with Ory outside the protected ticket system, then forwards verified identity to the Blood app over a private Unix socket. BloodAPI checks current tenant and resource access.](docs/diagrams/bloodapi-architecture.svg)

[Run the protected gateway example](docs/core/authorization.md) · [Editable architecture diagram](docs/diagrams/bloodapi-architecture.drawio)

## Features

![BloodAPI feature map: Core includes checked JSON, Problem Details, OpenAPI, versioned decisions, tenant authorization, local rate limits, health checks and shutdown, SSE, and HTTP caching. Optional previews cover simulated prompts, read-only MCP, and application caching. Signed webhooks and shared Redis quotas are test fixtures.](docs/diagrams/bloodapi-features.svg)

### Build an API clients can use

- **Typed routes and JSON validation.** Reject invalid ticket data before the handler runs, and catch replies that don’t match the contract. [Try the typed ticket API](examples/support-triage/typed-http/README.md)
- **Problem Details.** Tell the form which field to fix and give support a request ID to look up. [Send a bad ticket](examples/hello-ticket/README.md#try-a-mistake)
- **OpenAPI 3.1.** Give a frontend or integration team a contract generated from the same route declarations. [Generate and run a Blood client](examples/support-triage/typed-http/README.md#qualification)

### Run a shared help desk

- **Tenant authorization.** Check each request so agents can’t read or change another team’s tickets. [Try the protected ticket API](docs/core/authorization.md)
- **Versioned routing and weekly quotas.** Route a ticket without a model and show when an agent’s quota resets. Invalid requests don’t consume allowance. [Try a metered routing decision](docs/core/provider-free.md)
- **Health checks and shutdown.** Stop taking new work when a required dependency is unavailable or the app is shutting down. [Run the support export example](examples/support-triage/lifecycle/README.md)
- **SSE export progress.** Show progress while an export runs and stop work when the client disconnects. [Stream a support export](docs/core/streaming.md)

### How caching works

![A public request revalidates its last ETag and gets 304 if unchanged or 200 if changed. Protected replies check current access and return no-store. The optional application cache checks access and generation before reusing data.](docs/diagrams/bloodapi-caching.svg)

[Try HTTP revalidation](examples/catalog-browser/README.md) · [Protected response policy](docs/core/http-caching.md) · [Application-cache example](docs/batteries/application-cache.md)

## Optional batteries

These features are separate from Core. The previews and fixtures use sample data and are not production deployment guides.

### Runnable previews

- **Prompt endpoints (B01).** Classify a ticket [as JSON](docs/batteries/prompts.md) or [as a stream](docs/batteries/prompt-streaming.md). Both use a simulated provider. The [evaluation corpus](examples/support-triage/prompt-evaluation/README.md) is offline; no live provider is available.
- **MCP tools (B05).** Let an authorized client [look up a support queue](docs/batteries/mcp.md). The tool is read-only; it can’t assign tickets.
- **Application cache (B06a).** [Reuse a named queue response](docs/batteries/application-cache.md) across two API replicas sharing PostgreSQL. Both replicas still check access and freshness.

### Test fixtures only

- **Webhooks (B04).** [Replay a signed ticket update](docs/batteries/webhook-ingestion.md) after a lost reply without creating a second local inbox item. The fixture covers inbound retries; deployable inbound and outbound adapters are not available.
- **Shared quotas (B06b).** [Test one export allowance across two replicas](examples/support-triage/shared-limiter/authority/README.md), including quota refusal and store failure. The shared limiter is not available for apps; the [Core quota example](docs/core/limits.md) runs on one replica.

### Not available yet

- **Durable runs (B02).** Start work in the background, check or cancel it, and recover its event stream after a disconnect.
- **Agent approvals (B03).** Review a proposed ticket action before an agent may apply it.

See the [delivery plan](docs/delivery-plan.md) for each battery’s remaining checks.

## Documentation

Start with the [tutorial](docs/tutorial/first-steps.md), then explore [Advanced](docs/advanced.md), [Deployment](docs/deployment.md), [How to / recipes](docs/recipes.md), and [Reference](docs/reference.md). Read the [published guides](https://edwinjosechittilappilly.github.io/bloodapi/) or [search the docs](https://edwinjosechittilappilly.github.io/bloodapi/search/). The [source index](docs/README.md) links to the Markdown files in this repository.

- [Typed HTTP operations](docs/core/typed-http.md): registration, supported schemas, and checked output.
- [Problem Details](docs/core/problem-details.md): structured errors, request IDs, and an ingress replay.
- [Tenant authorization](docs/core/authorization.md): read, list, and update synthetic tickets behind a verified private gateway.
- [Runnable examples by capability](docs/README.md#runnable-examples-by-capability): checked requests, shutdown, protected tickets, weekly quotas, and provider-free decisions.
- [Ticket lifecycle](examples/ticket-lifecycle/README.md): a standalone Blood project showing GET, POST, PUT, PATCH, DELETE, HEAD, and OPTIONS.
- [Compatibility evidence](docs/compatibility/blood-toolchain.md): tested candidates and known gaps.
- [Release specification](SPEC.md) and [delivery plan](docs/delivery-plan.md): scope and release gates. [Research](research/) explains the planned agent, prompt, and decision integrations.

## Releases

Check [GitHub Releases](https://github.com/edwinjosechittilappilly/bloodapi/releases) for published versions and the [changelog](CHANGELOG.md) for unreleased changes. Start a [source-preview cut](docs/releases/preview.md#choose-a-cut) when a major feature merges, and review smaller changes weekly. Only publish a reviewed commit that passes release checks. No release tag has been published yet.

## Contributing

- [Check the library in your clone](CONTRIBUTING.md#check-your-checkout): fetch the pinned dependencies and check the source you’re editing.
- [Repository layout](docs/repository-layout.md): find the package, tests, examples, and plans.
- [Agent quickstart](docs/agents/quickstart.md): find ready work and its acceptance checks.

Issues and pull requests are welcome. Read the [contributing guide](CONTRIBUTING.md) before opening a PR, and use the [security policy](SECURITY.md) to report vulnerabilities privately.

Licensed under the [Apache License 2.0](LICENSE).
