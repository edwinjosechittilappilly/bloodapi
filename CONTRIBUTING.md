# Contributing to BloodAPI

BloodAPI is licensed under Apache-2.0. The repository is private: contributors need an invitation. Keep internal links, source, CI logs and release artifacts within the authorized repository unless a maintainer approves disclosure.

## Start with a use case

Read the [release specification](SPEC.md) and the [delivery plan](docs/delivery-plan.md). For behavior changes, identify the spec requirement and a concrete integration that needs it. Use Slipway, OpenSpec and Beads to review the plan, claim the work, and open a focused pull request against `trunk`.

## Verify a change

For changes to the candidate fixtures, use the [toolchain replay instructions](examples/support-triage/compat/README.md). For a product change, include the narrowest check that covers the behavior. Each runnable example should include prerequisites, a sample request or input, the expected output, and an error case with its expected result. Link the example from the developer guide and docs index.

Before requesting review, list the commands you ran and their outcomes in the PR. State compatibility limits separately from passing tests. Do not include secrets, customer data, or provider credentials. Wait for the required checks and independent review before merging; do not push directly to `trunk`.

For suspected vulnerabilities, follow [SECURITY.md](SECURITY.md) instead of opening an ordinary issue.
