# Application lifecycle

Use the [support export example](../../examples/support-triage/lifecycle/README.md) to see how readiness affects admission during a dependency outage and drain. The example README includes the replay command, sample HTTP requests, and expected output.

`GET /health/live` returns `200` while the listener can answer. `GET /health/ready` returns `200` after startup only while required dependencies are available and admission is open. Unready replies return `503`. Liveness is not a signal that business work will be admitted.

A `Lifecycle.Local(capacity)` instance starts unready. The application calls `start()` and publishes required dependency availability through `set_dependencies`. Call `stop_admission()` before initiating the native reactor drain. It latches irreversibly; a later successful dependency check cannot reopen admission.

`LifecycleGate` rejects unready business requests at the head and atomically checks readiness and reserves a slot again when a complete body reaches the handler. A request uploading a partial body has not been admitted. A synchronous handler owns its slot until return. The gate returns a correlated `503` problem on refusal. It does not qualify worker or streaming cancellation.

## Groups and middleware

Use `RouteGroup("/support")` to prefix native routes and `group_operations("/support", ...)` to apply the same prefix to the typed registrations checked by `bind`. `/health/live` and `/health/ready` are reserved for lifecycle probes.

Place `OrderedScopes("/support")` inside the admission layer. Global scope enters before group scope. A rejected request skips inner scopes, and entered scopes leave in reverse order. Scope ownership covers synchronous handler work, not response flushing or detached work.
