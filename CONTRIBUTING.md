# Contributing to BloodAPI

Fork [BloodAPI](https://github.com/edwinjosechittilappilly/bloodapi), clone your fork, and open a pull request against `trunk`. BloodAPI is licensed under Apache-2.0. Issues and PRs are public; share only synthetic requests and sanitized logs.

## Check your checkout

Use the [pinned Blood compiler](README.md#start-the-server). From the repository root:

```sh
blood --frozen pkg fetch
blood --frozen check
```

This checks the library in your clone. The [standalone examples](examples/README.md) that pin BloodAPI to a Git revision do not pick up edits to `src/`.

For wire behavior, choose the [compatibility replay case](examples/support-triage/compat/README.md) that covers your change. `core_probe` builds Hello Ticket and Typed Support Tickets from the current library source. It checks typed HTTP and OpenAPI, but those examples do not call `bloodapi.serve`. For public route registration and dispatch, run `blood --frozen test src/http/public_api_tests.blood`.

## Start with a use case

Read the [release specification](SPEC.md) and the [delivery plan](docs/delivery-plan.md). For behavior changes, identify the spec requirement and a concrete integration that needs it. Use Slipway, OpenSpec and Beads to review the plan, claim the work, and open a focused pull request against `trunk`.

## Verify a change

For changes to the candidate fixtures, use the [toolchain replay instructions](examples/support-triage/compat/README.md). For a product change, include the narrowest check that covers the behavior. Each runnable example should include prerequisites, a sample request or input, the expected output, and an error case with its expected result. Link the example from the developer guide and docs index.

For documentation changes, use the [native build and preview instructions](site/native/README.md). Open any touched deep links and verify example commands from the example's own directory. To update a README diagram, edit its JSON in `docs/diagrams/`, then run `node docs/diagrams/render.mjs` and commit the regenerated files.

Before requesting review, list the commands you ran and their outcomes in the PR. State compatibility limits separately from passing tests. Do not include secrets, customer data, or provider credentials. Wait for the required checks and independent review before merging; do not push directly to `trunk`.

For suspected vulnerabilities, follow [SECURITY.md](SECURITY.md) instead of opening an ordinary issue.

See [Source preview releases](docs/releases/preview.md) for the cut and rollback procedure, the [changelog](CHANGELOG.md) for included changes, and [GitHub Releases](https://github.com/edwinjosechittilappilly/bloodapi/releases) for published cuts.
