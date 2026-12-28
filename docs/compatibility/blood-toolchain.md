# Blood v0.0.25 compatibility evidence

This is the M0 investigation for [BloodAPI's upstream boundary](../../SPEC.md#2-boundary-with-blood). A replay that completes successfully records observations, including negative ones. It does not qualify a platform or permit a release while required seams remain blocked.

## Reproduce

From a clean checkout, follow the [compatibility fixture instructions](../../examples/support-triage/compat/README.md) with Python 3.11+, Git, Clang and nginx. The probes bind only loopback, use synthetic requests and do not require an identity or model provider. The candidate is GitHub release `v0.0.25`, source `427981f4d5a53da52eaa1f70b75170bd23c2de46`; the committed package lock verifies five first-party dependencies. The harness rejects unpinned archive bytes and ambient Blood toolchain overrides before execution.

Candidate replay targets are macOS arm64 and Linux x86-64. Local observations are from an Apple M2 Max running macOS 27.2.1 with Apple Clang 17.0.0 and nginx 1.27.4. CI results belong to the runner and head reported by the [qualification workflow](../../.github/workflows/blood-qualification.yml); a pinned download alone is not Linux evidence.

## Decisions from the probes

| Seam | Observation and consequence |
| --- | --- |
| Compiler and package graph | Blood reported `0.0.25` (store vintage `#e480e909`). Empty-cache package fetch populated five verified dependencies without changing the locked manifest projection, then frozen validation passed. Corrupt bytes and a conflicting toolchain override were rejected. |
| Typed route | A generated ticket route bound path, query, header and JSON fields on a real listener and returned the intended status. Reuse is plausible; the route fixture does not establish complete validation or production identity. See the [typed probe](../../examples/support-triage/compat/typed_README.md). |
| OpenAPI and errors | The summary omits request/response schemas and bindings despite retained endpoint descriptors. A result violating the fixture's `JsonSchema` reached the client. Both malformed JSON and well-formed invalid input returned `422`. The parser's `400` was plain text. C01/C02 require metadata augmentation and an earlier validation/error seam (`bloodapi-97n.3.6`, `bloodapi-97n.3.7`). |
| Admission and cleanup | The outer Exchange gate prevented the generated service from running for denial and quota cases. Its close hook did not release a reservation when a body was interrupted. A socket whose accepted descriptor was independently observed received `201` after the drain marker. C03/C05 need a different cleanup boundary and an application admission flag (`bloodapi-97n.3.11`). |
| Proxied SSE | The native writer emitted `no-cache`. An alternate head using public Blood API preserved `no-store` for early progress, a stalled-reader flood and drain. Disconnect and 4 KiB queue overflow released the slot. Drain produced EOF and a separate shutdown cleanup callback; neither is a terminal success event. C06/C07 still need the complete product event and lifecycle tests (`bloodapi-97n.3.8`). See the [stream probe](../../examples/support-triage/compat/stream_README.md). |
| Trap boundary | The compiled child reported the trap, exited `101` and disconnected an unrelated active stream. This proves a process-wide failure boundary, not automatic recovery. A production profile must separately instrument and limit failure impact. |

## RC benchmark decision

A short, non-proxied development run on the local M2 Max sent 24 `POST /tickets/42?priority=2` requests with `{"title":"reference"}` and four clients. All returned `201`. Observed p95 was 3.02 ms; listener RSS sampled at the end was 2,672 KiB. Neither is a production result or a peak-memory measurement.

Proposed RC reference profile (`bloodapi-97n.3.9`, pending independent review): Apple M2 Max, same candidate pin and nginx reference proxy, 5 s warmup and 30 s measurement. Use a 1 KiB JSON request and 16 concurrent HTTP clients, with 8 concurrent progress streams during the streaming case. Target p95 ≤ 25 ms for ticket responses, p95 ≤ 100 ms for first events, no failed expected-success requests, ≤ 128 MiB peak listener RSS and slot recovery ≤ 1 s after abort. Record runner configuration, request count, error classes, memory sample resolution and process loss/recovery separately. A production profile must qualify its own hardware, routing, quotas and supervisor targets; this proposal does not make a production SLA.
