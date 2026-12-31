
<div align="center">

<a href="examples/hello-ticket/README.md"><img src="docs/assets/banner.svg" alt="BloodAPI source preview: checked requests and replies, OpenAPI 3.1, clear errors, health and shutdown, tenant authorization, local weekly quotas, metered routing without a model, and synthetic JSON prompts. Try Hello Ticket." width="100%"></a>

<h1>BloodAPI</h1>

FastAPI-inspired typed HTTP for the Blood programming language.

<p>
  <a href="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml"><img alt="Blood qualification CI" src="https://github.com/edwinjosechittilappilly/bloodapi/actions/workflows/blood-qualification.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/license-Apache--2.0-blue"></a>
  <a href="https://github.com/anomalyco/blood/releases/tag/v0.0.25"><img alt="Blood 0.0.25" src="https://img.shields.io/badge/Blood-0.0.25-dc1f3a"></a>
  <a href="https://edwinjosechittilappilly.github.io/bloodapi/"><img alt="BloodAPI documentation" src="https://img.shields.io/badge/docs-BloodAPI-dc1f3a"></a>
  <a href="SPEC.md"><img alt="Status: source preview" src="https://img.shields.io/badge/status-source%20preview-6366F1"></a>
  <a href="docs/agents/quickstart.md"><img alt="Workflow: Slipway" src="https://img.shields.io/badge/workflow-Slipway-8b5cf6"></a>
</p>

[Quick start](#quick-start-hello-ticket) · [Why](#why-bloodapi) · [Features](#features) · [Docs](#documentation) · [Roadmap](#roadmap) · [Contributing](#contributing)

</div>

---

BloodAPI helps you build web APIs in [Blood](https://blood-lang.org/). Define what an endpoint accepts and returns once. BloodAPI checks the data and uses the same definition for OpenAPI. It is independent of the [Blood compiler and standard library](https://github.com/anomalyco/blood).

## Quick start: Hello Ticket

This is the complete [Hello Ticket server](examples/hello-ticket/main.blood). `POST /tickets` accepts a title and returns a receipt. It doesn't save tickets or need accounts, a database, or API keys.

```blood
namespace hello_ticket

@derive(std.Json, std.JsonSchema)
struct TicketInput { title: str }

@derive(std.Json, std.JsonSchema)
struct Ticket { title: str, status: str }

@derive(http.Api)
service Tickets {
    @http.post(path: "/tickets", status: 201)
    fn create(input: TicketInput) -> Ticket
}

layer Tickets.Local: Tickets {
    fn create(input: TicketInput) -> Ticket {
        Ticket { title: input.title.clone(), status: "received" }
    }
}

layer Checked(operation: bloodapi.Operation): http.Exchange needs { http.Exchange, std.sys.Random } {
    fn handle(meta: http.RequestMeta, mut request: http.Request, body: http.CompletedBody) -> http.Outcome {
        if meta.match_status == 200u16 {
            return bloodapi.dispatch_correlated(operation, meta, mut request, body)
        }
        if meta.match_status == 404u16 || meta.match_status == 405u16 {
            return .Reply(bloodapi.route_failure_reply(request))
        }
        http.Exchange.handle(meta, mut request, body)
    }
    ..
}

pub fn main() fails { bloodapi.RegistrationError, http.RouteConflict, std.sys.IoError } {
    let endpoint = Tickets.Http.contract().endpoints[0].clone()
    let operation = bloodapi.operation<TicketInput, Ticket>(move endpoint, .Public)
    let operations: Vec<bloodapi.Operation> = [operation.clone()]
    provide { std.sys.Host, Tickets.Local, Tickets.Http.App, http.Exchange.FromApp, Checked(operation), http.Ticker.None, http.WorkerLane.None, http.PipeLane.None, http.SseHub.None } {
        let (server, handle) = bloodapi.bind(operations, move http.ServerConfig {})?
        let port = handle.port()
        http.ServerHandle.release(move handle)
        std.sys.Stdio.eprintln("Listening on http://127.0.0.1:${port}")
        http.BoundServer.run(move server)?
    }
}
```

Install [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25), Clang 16 or newer, Git, and `curl`. The [example manifest](examples/hello-ticket/package.blood) installs BloodAPI as a Git dependency pinned to a commit; this source preview isn't a published release.

```sh
git clone https://github.com/edwinjosechittilappilly/bloodapi.git
cd bloodapi/examples/hello-ticket
blood pkg fetch
blood --frozen run hello_ticket.main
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

Stop the server with `Ctrl+C`. The [example guide](examples/hello-ticket/README.md) also shows a Blood client.

<p align="center">
  <a href="examples/hello-ticket/README.md"><img src="docs/assets/hello-ticket.gif" width="920" alt="Hello Ticket demo: a text title returns HTTP 201 with a receipt. A numeric title returns HTTP 422 with an invalid_type error at /title."></a>
</p>

## Why BloodAPI?

[Blood's `pkg/http`](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/README.md#http11-server) already gives you routing, typed Blood clients, and streaming. Use it directly when you want control over the HTTP exchange. Choose BloodAPI when other teams or tools depend on the API: it checks incoming data and outgoing JSON against the same contract it publishes as OpenAPI 3.1, and gives callers consistent errors with request IDs.

For a help desk, a bad ticket title is rejected before your handler runs. [Hello Ticket shows the error](examples/hello-ticket/README.md#try-a-mistake); the [typed ticket replay](examples/support-triage/typed-http/README.md#qualification) generates a client from the OpenAPI contract.

## Features

- **Checked requests and replies.** Reject a bad ticket before the handler runs and catch replies that do not match the contract. [Typed ticket API](examples/support-triage/typed-http/README.md)
- **OpenAPI 3.1.** Share the API contract with other tools. [Generate and run the create-ticket client](examples/support-triage/typed-http/README.md#qualification)
- **Clear errors.** Get the field to fix and a request ID to use when debugging. [Send a bad ticket](examples/hello-ticket/README.md#try-a-mistake)
- **Health checks and shutdown.** Stop admitting new work when an app is unready or draining. [Support export example](examples/support-triage/lifecycle/README.md)
- **Tenant authorization.** Check current grants before reading or changing a synthetic help-desk ticket. [Protected ticket authorization](docs/core/authorization.md)
- **Weekly quotas.** Check your own export usage on one replica and get a reset time when the allowance runs out. [Local quotas and overload](docs/core/limits.md)
- **Metered routing without a model.** Route tickets behind the verified private gateway and charge only admitted work. [Meter a protected ticket decision](docs/core/provider-free.md)
- **Ephemeral export streams.** Send progress and a final result over SSE. A disconnect cancels the export. [Stream a support export](docs/core/streaming.md)
- **Synthetic JSON prompts.** Try strict classification and review outcomes without connecting to a model provider. [Classify a ticket with a synthetic prompt](docs/batteries/prompts.md)

**Status:** source preview on Blood v0.0.25. No published package or production support yet. Hello Ticket needs no accounts or credentials. The protected examples use separate private fixtures; the issuer replay creates its own synthetic credentials.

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

The provider-free Core preview combines tenant authorization, local quotas, routing, and ephemeral export streams behind the same gateway. HTTP caching has a separate qualification gate.

The JSON prompt example uses a synthetic provider. Prompt streaming, live model integrations, restartable runs, supervised actions, retryable webhooks, MCP tools, application caching, and shared quotas remain planned. A basic service needs neither Redis nor a model. See the [support triage scenarios](examples/support-triage/README.md) and [release specification](SPEC.md) for their acceptance checks.

## Full-stack example: Protected Ticket Desk

The [Protected Ticket Desk](examples/protected-ticket-desk/README.md) serves a browser UI from Blood, with BloodAPI installed as a pinned package. Sign in with a synthetic identity, compare the same ticket ID across two tenants, and inspect the actual responses for validation, routing, and weekly quotas. The example uses a real local issuer and gateway. It needs no real customer data or model credentials.

## Contributing

- [Repository layout](docs/repository-layout.md): where the package, tests, examples, and plans live.
- [Agent quickstart](docs/agents/quickstart.md): locate the next ready task and its acceptance checks before editing.

Issues and pull requests are welcome. Read the [contributing guide](CONTRIBUTING.md) before opening a PR, and use the [security policy](SECURITY.md) to report vulnerabilities privately.

Licensed under the [Apache License 2.0](LICENSE).
