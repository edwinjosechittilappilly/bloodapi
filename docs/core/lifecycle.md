# Application lifecycle

Start the [support export example](../../examples/support-triage/lifecycle/README.md), then request its health endpoints using the printed address:

```sh
curl -i http://127.0.0.1:PORT/health/live
curl -i http://127.0.0.1:PORT/health/ready
```

Liveness returns `200` while the listener can answer. Readiness returns `200` after startup only while required dependencies are available and admission is open; otherwise it returns `503`. Liveness does not mean business work will be admitted. The example README includes the replay and outage and drain outcomes.

`Lifecycle.Local(capacity, max_age_ns)` starts unready. Call `start()` and report all required dependency checks with `set_dependencies`. Refresh before `max_age_ns`: an expired report rejects new work without releasing active slots or changing liveness. Call `stop_admission()` before native reactor drain. It latches irreversibly; a later successful check cannot reopen admission.

`LifecycleGate` rejects unready business requests at the head. For inline routes it checks readiness again and reserves a slot when the completed body reaches the handler. A partial upload is not admitted; the handler owns its slot until return. Refusals return a correlated `503` problem.

For `http.BodyPlan.Worker` with an active worker lane, also wrap the `http.WorkerHandler` with `LifecycleWorkerGate`, sharing the same `Lifecycle.Local`. Active lanes bypass `LifecycleGate.handle`. A queued job reaching the worker after drain is refused; an admitted job owns its slot until return. Set the native worker lane limit separately to bound queued work. Neither gate cancels a running worker or qualifies a streaming deadline.

## Groups and middleware

Use `RouteGroup("/support")` for native routes and `group_operations("/support", ...)` for the typed registrations checked by `bind`. `/health/live` and `/health/ready` are reserved for probes.

Place `OrderedScopes("/support")` inside admission. Global scope enters before group scope; rejected requests skip inner scopes, and entered scopes leave in reverse order. Scope ownership covers synchronous handler work, not response flushing or detached work.

## Browser access

CORS is off unless the application installs a policy. The example opts in only for `POST /support/exports` from exactly `https://console.example`, with optional `Content-Type` on preflight. Readiness and route checks precede approval. Preflight consumes no execution slot; actual requests still pass admission.

## Time budgets

Use separate transport, execution, and shutdown budgets. The example's cooperative worker checks a monotonic execution budget between waits of at most 5 ms, stops when drain starts, and returns before its slot is released. The listener closes and joins the worker pool before releasing it. The native replay checks the 250 ms execution timeout and drain cancellation each finish within two seconds, observes both cleanup events, and observes the pool join before listener exit.

A separate replay runs an export in an owned process group. It checks that an execution timeout returns `504`, drain returns `503`, and capacity stays held until the process group is gone. It observes each response through EOF, checks that canceled work produced no late effect, and verifies the worker pool joined. Run it with the pinned qualification toolchain:

```sh
sh examples/support-triage/compat/qualify.sh --case isolated_export_probe
```

Neither replay can force an arbitrary synchronous handler to stop in process. Give blocking dependencies their own timeouts. A timed socket close is not an HTTP response.

## Trusted forwarding

Direct listeners ignore forwarding headers. `forwarded_metadata` reads only one `X-Forwarded-For` and one `X-Forwarded-Proto` in `TrustedIngress` mode. Use that mode only behind the [private Unix ingress profile](problem-details.md#correlation-and-ingress), where nginx replaces both headers and discards alternate forwarding names. These fields are for observability, not authorization, tenant selection, or origin matching.
