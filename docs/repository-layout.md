# Repository layout

| Location | What belongs here |
| --- | --- |
| [`package.blood`](../package.blood), [`package.lock`](../package.lock) | Root Blood package and frozen dependencies. |
| Root `*.blood` | Core runtime modules. Keep a `*_tests.blood` file beside the behavior it exercises. |
| [`examples/support-triage/`](../examples/support-triage/README.md) | Runnable integration examples. Each README explains its purpose, exact commands, sample input, and expected success or failure output. |
| [`examples/support-triage/compat/`](../examples/support-triage/compat/README.md) | Disposable candidate replay code and upstream behavior probes. These are not production adapters. |
| [`docs/core/`](core/) | Guides for consumers of implemented core capabilities. |
| [`docs/agents/`](agents/) | Agent workflow, project vocabulary, and issue navigation. |
| [`docs/assets/`](assets/) | Repository-owned illustrations and badges. |
| [`openspec/`](../openspec/) | Change proposals, behavior scenarios and implementation tasks. |
| [`research/`](../research/) | Evidence and alternatives, separate from supported interfaces. |
| [`.github/workflows/`](../.github/workflows/) | CI, not the only place a verification command is documented. |

The candidate replay stages the root package in a clean directory. Do not move package files or tests without updating that staging, example commands, and CI together. Do not commit generated Python clients or temporary listener binaries.

Start from the [README](../README.md) to run the source preview or the [contributing guide](../CONTRIBUTING.md) to make a change.
