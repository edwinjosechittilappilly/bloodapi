# BloodAPI

Build typed HTTP APIs in [Blood](https://blood-lang.org/) with checked JSON and an OpenAPI contract.

**Source preview · Blood v0.0.30.** Use the Git-pinned BloodAPI package; there is no registry release or production deployment. Independent of the [Blood project](https://github.com/anomalyco/blood).

<a name="get-started"></a>
<a name="terminal"></a>

## Run it

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), plus Git and `curl`. Use Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64. Simple Ticket uses BloodAPI as a Git-pinned package and needs no database or API key.

```sh
git clone https://github.com/edwinjosechittilappilly/bloodapi.git
cd bloodapi/examples/simple-ticket
blood pkg fetch
blood --frozen run simple_ticket.main
```

Keep the server running. Copy its printed URL into a second terminal.

## Try a request

```sh
base=http://127.0.0.1:53142 # replace with the URL printed by the server
curl -i "$base/tickets/example"
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam"}'
```

`201 Created`: `{"title":"Printer jam","status":"received"}`

```sh
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

`422 Unprocessable Content` (`application/problem+json`): `{"errors":[{"code":"invalid_type","pointer":"/title"}]}` is the relevant part of the response. See the generated contract at `$base/openapi.json`, then stop the server with `Ctrl+C`.

<a name="read-by-task"></a>

## Core guides

### Tutorial

Follow the chapters in order, starting with a local ticket API:

1. [First steps](tutorial/first-steps.md)
2. [Path, query, header, and body](tutorial/parameters.md)
3. [Response models and status](tutorial/responses.md)
4. [Errors](tutorial/errors.md)
5. [Testing and OpenAPI](tutorial/testing-openapi.md)

### Explore by task

- [Advanced](advanced.md): typed dispatch, lifecycle, and ingress.
- [Deployment](deployment.md): preview limitations and operational guidance.
- [How to / recipes](recipes.md): clients, ticket operations, and contract checks.
- [Reference](reference.md): contracts, errors, lifecycle, and compatibility.
- [Runnable examples by capability](#runnable-examples-by-capability): choose a fixture with concrete requests and expected failures.

## Runnable examples by capability

These examples use sample data. [Catalog Browser](../examples/catalog-browser/README.md) and [Library Holds](../examples/library-holds/README.md) render their pages in Blood and run without frontend JavaScript. Use the pinned compiler; the authenticated ingress replay also needs the Ubuntu-only tools listed in its guide.

| Capability | Run this example | What to check |
| --- | --- | --- |
| C01 · Typed HTTP and OpenAPI | [Typed support tickets](../examples/support-triage/typed-http/README.md#qualification) | A generated Blood client decodes `201` for a string title and `422` for an invalid field. |
| C02 · Errors and correlation | [Ingress refusal replay](../examples/support-triage/compat/problem_README.md) | A malformed request gets a correlated refusal. A slow header or body can time out and close without an HTTP response. |
| C03 · Lifecycle and admission | [Support export](core/lifecycle.md) | Liveness stays healthy during drain; new work gets `503`, and an isolated export that exceeds its deadline gets `504`. |
| C04 · Tenant authorization | [Protected tickets](core/authorization.md) | An authenticated request without a tenant grant gets the same `404` as for a missing ticket. A request without credentials gets `401`. |
| C05 · Quotas and overload | [Local weekly quotas](core/limits.md) | Exhaustion returns `429` with `Retry-After`. Saturation returns `503` without charging usage. |
| C08 · Versioned decisions | [Protected ticket routing](core/decisions.md) | A known ticket routes without a model. An unknown category can require review; a failed judgment has a separate error. |
| M1 · Provider-free Core | [Meter a protected ticket decision](core/provider-free.md) | The same gateway verifies callers and meters decisions. Exhaustion returns `429`; another tenant can still route its own ticket. |
| C06 · Ephemeral event streams | [Stream a support export](core/streaming.md) | A protected export sends progress and a terminal result. A disconnect stops work, and the endpoint doesn't replay events. |
| C07 · HTTP caching | [Revalidate a category catalog](core/http-caching.md) | A public match returns a bodyless `304`; a protected ticket with revoked permission returns a denial instead. |
| B01a · Synthetic JSON prompts | [Classify a ticket with a synthetic prompt](batteries/prompts.md) | The fake returns a typed classification or review. Invalid provider output returns a redacted `502`, never a classification. |
| B01b · Synthetic prompt streaming | [Stream a synthetic ticket classification](batteries/prompt-streaming.md) | Receive provisional text over SSE, then a validated result. A disconnect stops the fake. |
| B04a · Synthetic webhook inbox | [Replay a signed webhook](batteries/webhook-ingestion.md) | Two signed deliveries get `202` and leave only one item; altered or conflicting deliveries are refused. |
| B05 · Read-only MCP lookup | [Read a support queue with MCP](batteries/mcp.md) | Discover and call one typed queue tool behind a private gateway that checks tenant access and Origin. |
| B06a · Synthetic application cache | [Cache a protected queue catalog](batteries/application-cache.md) | Read a named queue on either replica, acknowledge an update, and watch a paused old fill get rejected. Revoking a grant returns `404`. |

See the complete [Simple Ticket](../examples/simple-ticket/README.md) app, or use [Hello Ticket](../examples/hello-ticket/README.md) to follow explicit request and reply handling. Run [Ticket lifecycle](../examples/ticket-lifecycle/README.md) to see the common REST methods on one resource. Live model integrations and other planned batteries have separate [delivery milestones](delivery-plan.md).

For a browser walkthrough, run the [Protected Ticket Desk](../examples/protected-ticket-desk/README.md). It uses the BloodAPI package, a real loopback issuer, and the protected API to show tenant grants, validation and metered routing.

## When to use BloodAPI

[Blood HTTP](https://github.com/anomalyco/blood/blob/v0.0.30/pkg/http/README.md#http11-server) already routes requests and derives typed clients. Use it directly when you want to decide how each handler exchanges data. BloodAPI uses those routes and adds a contract you can hand to another team: typed OpenAPI 3.1, checked JSON replies, and errors that point to the invalid field.

The [protected ticket example](core/authorization.md) shows tenant permissions for a help desk. The [quota example](core/limits.md) uses a single-replica weekly meter, and the [decision example](core/decisions.md) produces routing advice without changing the ticket. You can replay a [synthetic signed inbox](batteries/webhook-ingestion.md); a deployable webhook profile and agent endpoints are not available.

<a name="agent"></a>

## Project

[Agent quickstart](agents/quickstart.md) · [Repository layout](repository-layout.md) · [Delivery plan](delivery-plan.md)

[Compatibility evidence](compatibility/blood-toolchain.md) · [Source preview releases](releases/preview.md) · [Core 1.0 release status](releases/core-1.0.md) · [Research](../research/)
