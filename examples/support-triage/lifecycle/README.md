# Support export lifecycle

This example shows that liveness and readiness answer different questions. It runs a disposable loopback export listener and uses synthetic control routes to toggle an example dependency and start drain. Those control routes are not deployment interfaces.

## Run

Install the [candidate prerequisites](../compat/README.md), then run from the repository root:

```sh
cd examples/support-triage/compat
python3 lifecycle_probe.py
```

Use `--archive /path/to/blood-0.0.25-<target>.tar.gz` to reuse a downloaded archive. The script builds the Blood listener, sends the requests below, checks a socket accepted before drain, and stops the listener.

The direct listener accepts at most a 1 KiB head, 16 header fields, and a 256-byte decoded body, with a 512-byte chunked wire limit. It sets a 1.5 s total receive budget, 500 ms read-progress limit, and 1 s write limit. A timed socket close is not an HTTP response. The replay checks header size and count, fixed and chunked body size, chunk framing amplification, stalled headers and bodies, and a slow-drip header that keeps making progress without extending the total budget.

The replay also injects a duplicate export registration and verifies startup fails before the listener reports a port.

This disposable fixture publishes synthetic dependency reports at startup and on `POST /fixture/dependency/up`; it does not poll a real backend. Its report expires after 30 seconds unless refreshed. The replay uses a shorter window in a separate process to verify that stale reports fail readiness and business admission while liveness stays healthy.

## Sample requests and expected results

| Input | Expected result |
| --- | --- |
| `GET /health/live` | `200`, body `live`, even during the simulated outage and while the listener is draining |
| `GET /health/ready` | `200` with `ready` when the dependency is available; `503` with `not ready` during outage or drain |
| `POST /fixture/dependency/down` | Toggle the fixture dependency off; subsequent business requests get `503` |
| `POST /fixture/dependency/up` | Restore readiness before drain |
| `POST /support/exports` with `Content-Type: application/json` and `{"queue":"billing"}` | `200`, body `{"queue":"billing","exported":true}` before drain. The unprefixed `POST /exports` returns `404`. |
| `OPTIONS /support/exports` with `Origin: https://console.example`, `Access-Control-Request-Method: POST`, and `Access-Control-Request-Headers: content-type` | `204`, empty body, exact allow-origin, `POST`, and `Content-Type`; a different origin gets `403`, and an unready listener gets `503` |
| `GET /exports/worker` | `200`, body `worker export completed`; the native worker lane runs under the same admission state |
| `POST /exports/worker/slow` | `504`, body `worker export exceeded its execution budget`; the synthetic job cooperatively stops and cleans up before the reply |
| `POST /exports/worker/drain`, then `POST /fixture/drain` on another connection after the worker enters | `503`, body `worker export canceled during drain`; the job cleans up and the server joins the worker pool |
| `POST /fixture/drain`, then a new export on an accepted socket | `503`, `application/problem+json`, type `urn:bloodapi:problem:service-unavailable` |

A request that sent only part of its body before drain also gets `503` when it finishes the upload. It never consumed an execution slot and does not enter the export handler. The slow worker checks a monotonic clock between bounded waits. The probe checks its cleanup and then sends a successful worker request to verify the slot was released. This does not qualify forced interruption or arbitrary blocking dependencies.
