# Design

## Context

[M0](../../../docs/compatibility/blood-toolchain.md) qualified an explicit `Exchange.check_head` gate and synchronous completed-body ownership. C02 qualified a private Unix upstream for trusted ingress; non-proxied transport refusals remain native.

## Goals / Non-Goals

- Build on C01 checked route metadata and C02 error and correlation behavior. Keep lifecycle controls independent of tenant auth, rate policy and SSE.
- Do not claim that a synchronous Blood handler can be forcibly interrupted, or that request timeouts constitute durable cancellation.

## Decisions

1. **One lifecycle state with two predicates.** Keep liveness independent of dependencies. Readiness gates admission based on startup, dependency availability, and a monotonic drain flag. Stop admission before initiating native drain, which otherwise admits already accepted idle sockets. Tests drive both dependency recovery and shutdown through a control seam, not environment hacks.
2. **Group once; unwind in reverse.** Compile route prefixes, declarations and middleware before binding. Global middleware wraps group middleware; request scope is acquired only after completed body and released on handler return or short-circuit. Do not attach execution reservations to `Exchange.check_head`. Startup ownership releases resources in reverse order on failure or shutdown.
3. **Separate transport from execution.** Configure Blood/header/body limits and the supported edge budget at startup. Assign a bounded application deadline from admission, independent of per-read socket inactivity. Qualify a bounded execution/cancellation seam on Blood v0.0.25 (e.g. worker dispatch plus cooperative cancellation and join). If forced timeout cannot be proven to stop the example work and release its scope, keep the slice gate open; never report a timed-out response as proof the work stopped.
4. **Explicit boundary and CORS.** Direct mode ignores proxy inputs. Trusted forwarding requires the existing isolated Unix profile to replace inbound forwarding headers before the application sees them. Treat forwarding as metadata only; C04 owns identity. CORS defaults off, uses exact origins, advertises no credentialed wildcard, varies by Origin, and gives no business admission bypass. An approved preflight exercises policy without invoking or reserving business work.

## Linearization and ownership

- Readiness is `started && dependencies_ok && !draining`. Required dependency checks update a bounded-age snapshot; stale counts as unavailable. Optional dependencies do not gate admission. Drain is a separate irreversible latch, including during startup or dependency recovery.
- A head check rejects obvious new work early. Admission means a successful atomic state recheck and slot reservation after body completion. Incomplete uploads do not count as admitted; drain closes their sockets within the transport deadline. Re-check each request on a reused connection. Health routes are reserved, bypass the business slot and CORS, and remain answerable only while the transport is alive.
- Only entered middleware unwinds, in reverse order. Release scope and slot exactly once after work actually stops and joins, never merely because the reply timed out. Stop admission, start native drain, finish or cancel admitted work and flush or close the wire, join workers, then release application dependencies. Continue cleanup after an individual cleanup error.
- Use monotonic receive and execution deadlines, including total head/body, connection idle/write, and `min(execution_deadline, drain_deadline)`. Measure edge/native ceilings for fixed and chunked bodies. Use a controlled clock for ordering and real sockets for transport. Guard the reply and any example side effect against a canceled job. If the required bounded stop/join is unproved, do not qualify the profile or release capacity early; document supervised process shutdown as containment, not successful cleanup.
- Direct mode ignores `Forwarded`, `X-Forwarded-*`, and `X-Real-IP`, including duplicates and case variants. Only a Unix listener inside the isolated ingress directory may use proxy-supplied metadata; the proxy replaces rather than appends it. Host or proxy metadata does not influence allowed origins. Check route and readiness before approving a preflight; it never consumes a business slot. On CORS-enabled routes, vary by Origin and by both preflight request headers for preflight responses. Reject null, repeated, or unconfigured origins, and reject wildcard origin configuration.

## Risks / Trade-offs

- Timeout scope and native cancellation may disagree → use separate test cases for receive deadline, execution deadline, and drain deadline; verify cleanup and no latent work.
- Lost readiness and stopped admission can race → use one state snapshot and check it at the head admission seam, including an accepted-but-idle socket.
- Startup and drain integration may require a native service adapter → retain the M0 control and document the latest tested pin and unsupported paths.

## Migration Plan

Existing C01/C02 buffered routes keep their request contracts. Adopt lifecycle configuration explicitly; provide a reversible profile and verify old and new listeners separately. No data migration.
