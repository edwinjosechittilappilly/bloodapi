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

## Use BloodAPI from another repository

The workspace examples resolve BloodAPI locally. To use it from your own package, declare a Git dependency pinned to a full commit SHA or a release tag. Blood ignores grants in fetched packages, so your own manifest grants capabilities to transitive dependencies. For an app that uses both BloodAPI and Blood's HTTP server, start with this manifest and replace `BLOODAPI_COMMIT` with a full commit SHA from the public repository:

```blood
Package {
    name: "hello_ticket"
    entry: "hello_ticket.main"
    toolchain: "0.0.25"
    deps: [
        Dep { name: "bloodapi", source: .Git { url: "https://github.com/edwinjosechittilappilly/bloodapi.git", rev: "BLOODAPI_COMMIT" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    ]
    grants: [
        Grant { via: ["http", "schedule"], caps: [.Clock] }
        Grant { via: ["http", "tls"], caps: [.Fs] }
        Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
```

Save it as `package.blood` outside the BloodAPI checkout. Copy [Hello Ticket's `main.blood`](../examples/hello-ticket/main.blood) next to it, then run:

```sh
blood pkg lock
blood --frozen pkg fetch
blood --frozen run hello_ticket.main
```

Commit your `package.lock`. See the [Blood package guide](https://github.com/anomalyco/blood/blob/v0.0.25/docs/guide/packages.md) for capability grants and pinning.
Start from the [README](../README.md) to run the source preview or the [contributing guide](../CONTRIBUTING.md) to make a change.
