# BloodAPI

Typed HTTP for [Blood](https://blood-lang.org/). Describe a route once, check its inputs and outputs, and generate a client from the same OpenAPI contract.

[Run the ticket example](../examples/hello-ticket/README.md)

**Source preview · Blood v0.0.25.** Independent of the [main Blood project](https://github.com/anomalyco/blood). Not a published package or a production deployment.

## Get started

### Terminal

Run [Hello Ticket](../examples/hello-ticket/README.md), a one-route Blood API. Send a ticket title to see a receipt, then try a number to see a validation error. No database or API key is needed.

### Agent

Run `bd ready`, then follow the [agent quickstart](agents/quickstart.md). Use the reviewed OpenSpec change and verify a runnable example before requesting review.

## Read by task

- [Repository layout](repository-layout.md): find the package, tests, guides, and integration examples.
- [Agent quickstart](agents/quickstart.md): Slipway, Beads, OpenSpec, and the review workflow.

- [Delivery plan](delivery-plan.md): requirement-to-PR sequence, example and guide ownership, and release checks.
- [Typed HTTP operations](core/typed-http.md): registration, checked JSON replies, and a generated-client example.
- [Problem Details](core/problem-details.md): machine-readable failures, request IDs, and ingress replay.
- [Application lifecycle](core/lifecycle.md): health endpoints, readiness, and request admission during drain.
- [Authenticated ingress replay](../examples/support-triage/auth-edge/README.md): token renewal and refusal at a private Blood listener. Tenant authorization is still planned.
- [Blood toolchain compatibility evidence](compatibility/blood-toolchain.md): candidate results and release blockers.
- [Blood toolchain qualification plan](../openspec/changes/qualify-blood-toolchain/proposal.md): scope and probe scenarios.
- [Support triage scenarios](../examples/support-triage/README.md): example interactions and expected outcomes. These are planned interfaces until the corresponding fixtures land.
- [Release specification](../SPEC.md): requirements that govern the plans and examples.
