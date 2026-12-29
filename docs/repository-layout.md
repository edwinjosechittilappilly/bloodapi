# Repository layout

| Location | What belongs here |
| --- | --- |
| [`workspace.blood`](../workspace.blood), [`package.blood`](../package.blood), [`package.lock`](../package.lock) | Workspace members, the library package, and frozen dependencies. |
| [`src/contracts/`](../src/contracts/) | Typed operation registration and OpenAPI generation. |
| [`src/http/`](../src/http/) | Request, response, and middleware-facing HTTP policy. |
| [`src/lifecycle/`](../src/lifecycle/) | Health, admission, shutdown, and scoped middleware. |
| [`examples/hello-ticket/`](../examples/hello-ticket/README.md) | Smallest runnable app. Examples are separate workspace packages, not library source. |
| [`examples/support-triage/`](../examples/support-triage/README.md) | Runnable integration examples. Each README explains its purpose, exact commands, sample input, and expected success or failure output. |
| [`examples/support-triage/compat/`](../examples/support-triage/compat/README.md) | Disposable candidate replay code and upstream behavior probes. These are not production adapters. |
| [`docs/core/`](core/) | Guides for consumers of implemented core capabilities. |
| [`docs/agents/`](agents/) | Agent workflow, project vocabulary, and issue navigation. |
| [`docs/assets/`](assets/) | Repository-owned illustrations and badges. |
| [`openspec/`](../openspec/) | Change proposals, behavior scenarios and implementation tasks. |
| [`research/`](../research/) | Evidence and alternatives, separate from supported interfaces. |
| [`.github/workflows/`](../.github/workflows/) | CI, not the only place a verification command is documented. |

Keep each `*_tests.blood` file next to the library code it tests. Run `blood --frozen check` from the workspace root and run examples by their entrypoint, such as `blood --frozen run hello_ticket.main`. The compatibility replay must qualify the packaged `src/` layout. Do not commit generated clients, build caches, or temporary binaries.

Start from the [README](../README.md) to run the source preview or the [contributing guide](../CONTRIBUTING.md) to make a change.
