# C06/C07: nginx SSE cache-policy seam

**Historical raw Blood experiment:** Blood v0.0.25's built-in SSE writer emitted `Cache-Control: no-cache`, not the required `no-store`. This fixture's nginx configuration hides the upstream `Cache-Control` and adds exactly one `Cache-Control: no-store` to responses. That is a gateway behavior, not a writer fix or framework default. The separate public response-head experiment below also observed direct `no-store`; neither experiment qualified the complete contract. BloodAPI protected stream and caching replays are separate from these raw Blood experiments; see [streaming](../../../docs/core/streaming.md) and [HTTP caching](../../../docs/core/http-caching.md). No hosted v0.0.28 qualification is claimed.

The industry scenario is a helpdesk dashboard receiving progress while a support response is prepared ([C06/C07 in SPEC](../../../SPEC.md)). Preventing storage of sensitive streams matters when a shared intermediary serves multiple customers. This fixture has no real tickets, tenant data, authentication, model provider, or application producer; it cannot establish tenant isolation or an actual cancellation of business work.

## Reproduce

With the [pinned Blood compiler](README.md) and locked packages available, plus Clang, nginx, curl and `lsof`:

```sh
cd examples/support-triage/compat
blood pkg fetch
sh sse_policy.sh
```

The script checks the compiler version, builds a separate namespaced Blood listener and reuses the existing native observer **only** to select a loopback port. It starts a private nginx, verifies that nginx owns its loopback listener, uses real HTTP sockets and deletes its temporary configuration on exit. `BLOOD=/path/to/blood` selects the compiler. For a provenance-verified compiler use the checksum-verified archive procedure in [README.md](README.md); the standalone script checks the reported version, not the archive digest. The proxy configuration uses `proxy_buffering off`, `proxy_hide_header Cache-Control`, and `add_header Cache-Control no-store always`. The override applies to every response on this fixture's location, not just SSE. A real deployment must scope and verify its own policy.

## Observed with Blood v0.0.25

Darwin arm64, Blood `0.0.25 (store vintage #e480e909)`, nginx `1.27.4`; standalone command exited 0:

- Direct `GET /hold`: HTTP 200, `text/event-stream`, one literal `Cache-Control: no-cache`; progress was received while the stream was held open. This is **not** a passing direct `no-store` result.
- Gateway `GET /completed`: HTTP 200 and exactly one `Cache-Control: no-store`; the exact ordered frames were `progress` (`id: 1`, `data: working`) then `completed` (`id: 2`, `data: validated`).
- Gateway `GET /errored`: the same policy and progress, followed by `error` (`id: 2`, `data: producer_failed`), not a success event.
- While `GET /hold` occupied the only fixture slot, a second `GET /hold` returned `409` with `occupied`. After disconnect, `/status` returned `200 available` within the bounded observation period.
- With `/hold` active, `GET /drain` returned `200 draining`; the stream reached clean EOF with only its progress frame, and the Blood shutdown callback was observed. EOF without a terminal event is **incomplete**, not a successful completion.

The completed/error cases deliberately write their terminal frame in the initial response and remain open until the client disconnects. `validated` is a fixture marker, not proof of typed output validation; the fixture does not prove terminal-event delivery after asynchronous production, automatic terminal close, upstream timeout, heartbeat, or durable result semantics. Disconnect proves this fixture's slot becomes available, not cancellation of a real producer. The existing [stream probe](stream_README.md) covers additional queue overflow and trap observations; neither probe alone qualifies the complete C06 contract or C07's ticket/catalog requirements.

Independent verification should rerun this command from a clean checkout with the verified archive on each proposed target, inspect the exact wire frames and single cache header, test edge bypass refusal and shared-cache behavior in the intended deployment, then separately exercise real typed validation, producer cancellation, terminal/timeout paths, slow readers and drain. No additional target or deployed boundary is claimed by this observation.

## Provisional v0.0.26 comparison

On Darwin arm64 with nginx 1.27.4, the same fixture was run in separate disposable copies with isolated package, build and XDG caches and `BLOOD_STD_STORE` unset. The baseline used the checksum-verified v0.0.25 archive; the candidate used the verified upstream v0.0.26 compiler (`#26b18274`, store vintage `#33f2e756`), with its copy's toolchain and lock updated to v0.0.26 (HTTP package commit `5e39bf1df33b6f948a10ad29dc8060682bf0233d`). No repository pin was changed.

Both versions produced exactly `Cache-Control: no-cache` directly through `begin_event_stream` (which calls `SseWriter.begin`); the native nginx probe also reported `FAIL cache-no-store` for that writer on both versions, despite its overall zero exit status. Both delivered the held progress frame through nginx, returned the occupied slot after disconnect, delivered the fixture's explicit completed and error frames, and reached drain EOF without a terminal frame. The gateway's no-store result remains an override, not writer behavior. This comparison did not qualify C06/C07: the fixture has no real producer, so slot release does not prove producer cancellation, and EOF is not completion.

To rerun this historical comparison, use two disposable copies of the [original compatibility fixture at `9ca813f`](https://github.com/edwinjosechittilappilly/bloodapi/tree/9ca813f76675168d8129d3585ff76228a382b236/examples/support-triage/compat). The current fixture uses a different listener API. In the baseline copy, run `blood pkg fetch` with the verified v0.0.25 compiler, then `sh sse_policy.sh` and `sh stream_native.sh`. In the candidate copy, change the manifest toolchain and `sse_policy.sh` version guard to `0.0.26`, run `blood pkg update` and `blood pkg fetch`, then run both scripts with the verified v0.0.26 compiler.

For each copy, use its compiler on `PATH` and in `BLOOD`, set `BLOOD_TOOLCHAIN=local` and `BLOOD_TOOLCHAIN_AUTO=0`, and use distinct empty `BLOOD_PKG_CACHE`, `BLOOD_CACHE_DIR`, and `XDG_CACHE_HOME` directories. Unset `BLOOD_STD_STORE` to use the compiler's bundled store. Confirm the candidate lock resolves the v0.0.26 tag and commit above. Inspect individual `FAIL` lines, not just the exit code.

## Historical public response-head producer experiment

`sh sse_producer.sh` builds a separate pinned-v0.0.25 research fixture; it does not modify the existing routes. On Darwin arm64 with nginx 1.27.4 and the checksum-verified compiler, it passed both direct and unmodified nginx-proxied cases: exactly one `Cache-Control: no-store`, a progress frame while a single slot was occupied, explicit success and error frames followed by EOF, disconnect followed by producer stop acknowledgement and process join before slot availability, and drain EOF with no terminal frame. The proxy only disables buffering; it does not rewrite cache headers. The fixture uses `begin_response`, public header functions, `StartSse`, and `push_sse_sockets`, not the built-in SSE writer. A wrapper controls a bounded synthetic counter worker through a parent-owned pipe, stops and reaps it on a stop request or pipe EOF, and is joined before slot release. The script checks exact frames and join-before-availability log order, requires the progress frame's terminating blank line, and checks listener-only interruption leaves neither process alive on both paths.

The stream has no command-wide process deadline: startup, acknowledgement and join use fresh two-second waits, rather than reusing a deadline that may already have expired during a long-lived stream. The child owns a process group so forced abort includes its worker; ordinary listener death still closes the parent pipe. In both paths a repeat held the identified worker alive for 5.5 seconds after progress, then observed cancellation and join before slot release with neither PID remaining. A deliberately stalled wrapper separately exercised bounded group abort; the failed listener did not release the slot. Its five-second stall occurs only after an explicit stop, not on pipe EOF. Listener interruption both before and during that stall left no process in the producer group. These are fixture observations, not a general deadline guarantee.

This is a narrow transport and synthetic-process observation, not a release qualification: the `validated` success value is only a fixture marker, and control requests stop the child to select the success or error frame rather than demonstrate naturally completed or validated work. The join briefly blocks this single reactor, and this experiment does not establish bounded cancellation latency under arbitrary producers, typed validation, heartbeat, deadline or slow-reader behavior, shared-cache isolation, or the full C06/C07 contract. Drain EOF remains incomplete. The spec requires those outcomes, not a particular SSE header writer; it does not exclude the public response-head route. No production path is activated.
