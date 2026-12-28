# Application lifecycle

Use the [support export example](../../examples/support-triage/lifecycle/README.md) to see how readiness affects admission during a dependency outage and drain. The example README includes the replay command, sample HTTP requests, and expected output.

`GET /health/live` returns `200` while the listener can answer. `GET /health/ready` returns `200` after startup only while required dependencies are available and admission is open. Unready replies return `503`. Liveness is not a signal that business work will be admitted.

A `Lifecycle.Local(capacity, max_age_ns)` instance starts unready. The application calls `start()` and publishes the result of checking all required dependencies through `set_dependencies`. Refresh the report before it reaches `max_age_ns`: expiry rejects new work without releasing active slots or changing liveness. Call `stop_admission()` before initiating the native reactor drain. It latches irreversibly; a later successful dependency check cannot reopen admission.

`LifecycleGate` rejects unready business requests at the head. For inline routes, it atomically checks readiness again and reserves a slot when the completed body reaches the handler. A request uploading a partial body has not been admitted. The handler owns its slot until return. Refusals return a correlated `503` problem.

For `http.BodyPlan.Worker` with an active worker lane, install `LifecycleWorkerGate` around the `http.WorkerHandler` as well. Active lanes bypass `LifecycleGate.handle`; both gates must share the same `Lifecycle.Local` instance. A queued job that reaches the worker after drain is refused without entering the handler, and an admitted job owns its slot until return. Set the native worker lane limit separately to bound queued work. Neither gate cancels a running worker or qualifies a streaming deadline.

## Groups and middleware

Use `RouteGroup("/support")` to prefix native routes and `group_operations("/support", ...)` to apply the same prefix to the typed registrations checked by `bind`. `/health/live` and `/health/ready` are reserved for lifecycle probes.

Place `OrderedScopes("/support")` inside the admission layer. Global scope enters before group scope. A rejected request skips inner scopes, and entered scopes leave in reverse order. Scope ownership covers synchronous handler work, not response flushing or detached work.

## Browser access

CORS is off unless the application installs a policy. The example opts in only for `POST /support/exports` and accepts the exact `https://console.example` origin, with optional `Content-Type` on preflight. Readiness and route checks run before approval. Preflight does not consume an execution slot, and the actual request still passes through admission.

## Time budgets

Use separate transport, execution, and shutdown budgets. The example uses the native receive and write limits listed in its README. A cooperative worker checks a monotonic execution budget between bounded waits, stops on drain, and returns before its slot is released. The server joins the worker pool before releasing it. This cannot interrupt a blocking dependency that ignores cancellation; give external calls their own timeouts. A timed socket close is not an HTTP response.

## Trusted forwarding

Direct listeners ignore forwarding headers. `forwarded_metadata` reads only one `X-Forwarded-For` and one `X-Forwarded-Proto` in `TrustedIngress` mode. Select that mode only behind the [private Unix ingress profile](problem-details.md), where nginx replaces both headers and discards alternate forwarding names. These fields are for observability, not authorization, tenant selection, or origin matching.
