# Repository layout

| Location | What belongs here |
| --- | --- |
| [`workspace.blood`](../workspace.blood), [`package.blood`](../package.blood), [`package.lock`](../package.lock) | Workspace members, the library package, and frozen dependencies. |
| [`src/contracts/`](../src/contracts/) | Typed operation registration and OpenAPI generation. |
| [`src/http/`](../src/http/) | Request, response, and middleware-facing HTTP policy. |
| [`src/lifecycle/`](../src/lifecycle/) | Health, admission, shutdown, and scoped middleware. |
| [`examples/`](../examples/README.md) | Start with Simple Ticket; the index lists what each runnable example needs. The standalone packages have their own lockfiles. |
| [`examples/support-triage/`](../examples/support-triage/README.md) | Runnable integration examples. Each README explains its purpose, exact commands, sample input, and expected success or failure output. |
| [`examples/support-triage/compat/`](../examples/support-triage/compat/README.md) | Disposable candidate replay code and upstream behavior probes. These are not production adapters. |
| [`docs/core/`](core/) | Guides for consumers of implemented core capabilities. |
| [`docs/batteries/`](batteries/) | Opt-in battery guides, including the [read-only MCP fixture](batteries/mcp.md). |
| [`docs/agents/`](agents/) | Agent workflow, project vocabulary, and issue navigation. |
| [`docs/assets/`](assets/) | Repository-owned illustrations and badges. |
| [`openspec/`](../openspec/) | Change proposals, behavior scenarios and implementation tasks. |
| [`research/`](../research/) | Evidence and alternatives, separate from supported interfaces. |
| [`.github/workflows/`](../.github/workflows/) | CI, not the only place a verification command is documented. |

Keep each `*_tests.blood` file next to the library code it tests. Run `blood --frozen check` from the repository root to check the library. Run each example from its own directory, following its README. The compatibility replay stages the current library source separately so the pins in the public examples cannot hide an integration regression.

## Use BloodAPI from another repository

The examples use the same Git dependency setup as an application in another repository. To create your own package, declare BloodAPI at a full commit SHA. Blood ignores grants in fetched packages, so your own manifest grants capabilities to transitive dependencies. For an app that uses both BloodAPI and Blood's HTTP server, replace `BLOODAPI_COMMIT` below with a full commit SHA from the public repository:

```blood
Package {
    name: "hello_ticket"
    entry: "hello_ticket.main"
    toolchain: "0.0.29"
    deps: [
        Dep { name: "bloodapi", source: .Git { url: "https://github.com/edwinjosechittilappilly/bloodapi.git", rev: "BLOODAPI_COMMIT" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    ]
    grants: [
        Grant { via: ["http", "schedule"], source: .Blood, caps: [.Clock] }
        Grant { via: ["http", "tls"], source: .Blood, caps: [.Fs] }
        Grant { via: ["http", "tls.io"], source: .Blood, caps: [.Fs, .Net] }
    ]
}
```

Save it as `package.blood` outside the BloodAPI checkout. Copy [Hello Ticket's `main.blood`](../examples/hello-ticket/main.blood) next to it, then run:

```sh
blood pkg lock
blood --frozen pkg fetch
blood --frozen run hello_ticket.main
```

Commit your `package.lock`. See the [Blood package guide](https://github.com/anomalyco/blood/blob/v0.0.29/docs/guide/packages.md) for capability grants and pinning.
