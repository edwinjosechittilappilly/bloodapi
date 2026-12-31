# Agent quickstart

BloodAPI uses [Slipway](https://github.com/edwinjosechittilappilly/slipway), Beads, and OpenSpec. Use a local clone, keep branches focused, and do not publish secrets, customer data, or security reports.

Read the [official Blood skill](../../.agents/skills/blood/SKILL.md) before editing `.blood` files. It is copied unchanged from [Anomaly's Blood v0.0.25 source](https://github.com/anomalyco/blood/tree/427981f4d5a53da52eaa1f70b75170bd23c2de46/skills/blood), with its examples, references, and [MIT license](../../.agents/skills/blood/LICENSE). Follow the [Hello Ticket setup](../../examples/hello-ticket/README.md) for BloodAPI's compiler pin; the upstream skill's installation example uses an older version.

Install the tools using the [Slipway README](https://github.com/edwinjosechittilappilly/slipway) if they are not on your path. Then, from the repository root:

```sh
slipway doctor
bd prime
bd ready
openspec list
```

1. Read [SPEC.md](../../SPEC.md) and the [delivery plan](../delivery-plan.md). Choose one ready Bead, read its acceptance criteria and blockers, and claim it with `bd update ID --claim`.
2. Use an isolated branch or worktree. For behavior changes, use the matching reviewed OpenSpec proposal and check its tasks with `openspec instructions apply --change NAME`.
3. Implement and run the narrowest relevant local check. Update the corresponding [example](../../examples/support-triage/README.md) with a run command, sample request and expected output. Link the example from its guide and the docs index.
4. Open a PR against the repository’s default branch with the spec, Bead, and observed checks. Close the implementation Bead only after the reviewed commit merges.

See the [repository map](../repository-layout.md) for file locations and [contributor guidance](../../CONTRIBUTING.md) for disclosure and review rules. `slipway ui` opens the task board locally.
