
<div align="center">

<a href="examples/hello-ticket/README.md"><img src="docs/assets/banner.svg" alt="BloodAPI: build web APIs in Blood with checked requests and replies, OpenAPI, clear errors, and health checks. Try Hello Ticket." width="100%"></a>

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

[Why](#why-bloodapi) · [Features](#features) · [Quick start](#quick-start) · [Docs](#documentation) · [Roadmap](#roadmap) · [Contributing](#contributing)

</div>

---

BloodAPI helps you build web APIs in [Blood](https://blood-lang.org/). Define what an endpoint accepts and returns once. BloodAPI checks the data and uses the same definition for OpenAPI. It is independent of the [Blood compiler and standard library](https://github.com/anomalyco/blood).

## Why BloodAPI?

[Blood's `pkg/http`](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/README.md#http11-server) already gives you routing, typed Blood clients, and streaming. Use it directly when you want control over the HTTP exchange. Choose BloodAPI when other teams or tools depend on the API: it checks incoming data and outgoing JSON against the same contract it publishes as OpenAPI 3.1, and gives callers consistent errors with request IDs.

For a help desk, a bad ticket title is rejected before your handler runs. [Hello Ticket shows the error](examples/hello-ticket/README.md#try-a-mistake); the [typed ticket replay](examples/support-triage/typed-http/README.md#qualification) generates a client from the OpenAPI contract.

## Features

- **Checked requests and replies.** Reject a bad ticket before the handler runs and catch replies that do not match the contract. [Typed ticket API](examples/support-triage/typed-http/README.md)
- **OpenAPI 3.1.** Share the API contract with other tools. [Generate and run the create-ticket client](examples/support-triage/typed-http/README.md#qualification)
- **Clear errors.** Get the field to fix and a request ID to use when debugging. [Send a bad ticket](examples/hello-ticket/README.md#try-a-mistake)
- **Health checks and shutdown.** Stop admitting new work when an app is unready or draining. [Support export example](examples/support-triage/lifecycle/README.md)

**Status:** source preview on Blood v0.0.25. No published package or production support yet. The reference example uses synthetic data and needs no accounts or credentials.

## Quick start

Try the [Hello Ticket example](examples/hello-ticket/README.md). Copy the example folder or run it in place. Its manifest and lockfile pin BloodAPI; you don't need a database, account, or API key.

Send `{"title":"Printer jam"}` to `POST /tickets` and the server responds with `201 Created` and a receipt. Send `{"title":42}` and the server responds with `422` and points to `/title`. The example guide shows how to run both requests.

<p align="center">
  <a href="examples/hello-ticket/README.md"><img src="docs/assets/hello-ticket.gif" width="920" alt="Hello Ticket demo: a text title returns HTTP 201 with a receipt. A numeric title returns HTTP 422 with an invalid_type error at /title."></a>
</p>

## Documentation

Start with the [tutorial](docs/tutorial/first-steps.md), then explore [Advanced](docs/advanced.md), [Deployment](docs/deployment.md), [How to / recipes](docs/recipes.md), and [Reference](docs/reference.md). Read the [published guides](https://edwinjosechittilappilly.github.io/bloodapi/) or [search the docs](https://edwinjosechittilappilly.github.io/bloodapi/search/). The [source index](docs/README.md) links to the Markdown files in this repository.

- [Typed HTTP operations](docs/core/typed-http.md): registration, supported schemas, and checked output.
- [Problem Details](docs/core/problem-details.md): structured errors, request IDs, and an ingress replay.
- [Tenant authorization](docs/core/authorization.md): read, list, and update synthetic tickets behind a verified private gateway.
- [Runnable examples by capability](docs/README.md#runnable-examples-by-capability): checked requests, correlated errors, shutdown, and tenant authorization.
- [Ticket lifecycle](examples/ticket-lifecycle/README.md): a standalone Blood project showing GET, POST, PUT, PATCH, DELETE, HEAD, and OPTIONS.
- [Compatibility evidence](docs/compatibility/blood-toolchain.md): tested candidates and known gaps.
- [Source preview releases](docs/releases/preview.md): release cadence, qualification, and rollback. See the [changelog](CHANGELOG.md) and [published releases](https://github.com/edwinjosechittilappilly/bloodapi/releases).
- [Release specification](SPEC.md) and [delivery plan](docs/delivery-plan.md): scope and release gates. [Research](research/) explains the planned agent, prompt, and decision integrations.

## Roadmap

The protected ticket example uses OAuth and current tenant grants in an isolated fixture. The planned core adds abuse limits, weekly usage quotas, event streams, HTTP caching, and rule-based decisions. For a help desk like those built on the [Zendesk Tickets API](https://developer.zendesk.com/api-reference/ticketing/tickets/tickets/), that means keeping each team's tickets private and routing routine tickets without sending them to a model.

Optional batteries build on that core: classify an ambiguous ticket with a versioned prompt, resume a run after a restart, require approval before changing a ticket, notify a partner with [retryable webhooks](https://docs.stripe.com/webhooks/best-practices), or let an MCP client look up an approved queue. Redis is optional for shared quota counters or application caching. A basic service needs neither Redis nor a model.

These integrations are planned. See the [support triage scenarios](examples/support-triage/README.md) and [release specification](SPEC.md) for examples and acceptance checks.

## Contributing

- [Repository layout](docs/repository-layout.md): where the package, tests, examples, and plans live.
- [Agent quickstart](docs/agents/quickstart.md): locate the next ready task and its acceptance checks before editing.

Issues and pull requests are welcome. Read the [contributing guide](CONTRIBUTING.md) before opening a PR, and use the [security policy](SECURITY.md) to report vulnerabilities privately.

Licensed under the [Apache License 2.0](LICENSE).
