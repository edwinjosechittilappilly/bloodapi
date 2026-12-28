# Design

## Context

[C01](../../../docs/core/typed-http.md) emits matched buffered errors through `dispatch`. Blood v0.0.25 documents that `Exchange.on_send` does not see transport refusals. Treat this as a qualification gate, not a place to rewrite native response bytes or infer error types from messages.

## Goals / Non-Goals

- Share a safe Problem Details constructor and typed mapping across existing input, parameter, and output errors.
- Qualify one supported ingress and keep native refusal evidence visible. Do not build identity verification, storage, traffic shaping, or a general-purpose HTTP parser.

## Decisions

1. **One mapping, typed causes.** For existing C01 application errors, replace duplicate rendering with a shared encoder, retaining type URIs and error locations. Add domain-neutral typed outcomes for `401`, `403`, concealed `404` and `409`; the example supplies deterministic service outcomes, not security claims about future C04 or persistent idempotency.
2. **Edge-owned transport errors.** Probe the pinned nginx ingress used for M0 as the candidate supported front door. Use explicit ingress-local error mappings, set upstream limits so configured public limits are enforced at ingress, and keep application-generated problem replies intact. Document the trusted loopback upstream and prevent direct bypass in the supported deployment. If a native pre-dispatch refusal remains externally reachable and cannot be safely mapped without rewriting upstream responses, keep the gate open and require a supported typed refusal hook or a better ingress contract. Do not treat a passing application-only probe as C02 completion.
3. **Correlation without caller trust.** Direct mode is the default and ignores incoming correlation headers. Explicit trusted-ingress configuration requires a private upstream listener reachable only by the authorized ingress; a loopback fixture proves transport behavior, not host isolation. The ingress replaces all inbound `X-Request-Id` fields with one generated value via `proxy_set_header`, emits one response ID even on local errors (`add_header … always`), and avoids duplicate upstream response headers. A problem body uses that same ID. Correlation is not authentication or a permission input.
4. **Independent wire checks.** Exercise a real nginx-to-Blood listener, status and media type mapping, protocol headers, stable field locations, correlation and forged-header replacement. Test that typed and transport rejections skip the handler. Verify redaction with synthetic canaries and capture both output streams. Preserve C01 generated-client acceptance on both candidate systems.

## Risks / Trade-offs

- Ingress and upstream have different parser ceilings → task 1.1 records pinned versions and tests request line, aggregate and per-field headers, body size, header timeout, body timeout, and method handling. For each row record the owner, both limits, boundary behavior, public status, problem, headers and logs. Verify nginx-local `error_page` handling at the server/default-server level with `proxy_intercept_errors off`; explicitly measure internal status normalization rather than assuming `431` or `501`.
- The ingress may log rejected input independently → capture nginx access/error logs and Blood stdout/stderr, use safe log formats and verify canaries; an observable default leak blocks the profile.
- Intercepting native problem replies can lose headers and details → use explicit ingress-local handlers and show valid upstream replies pass unmodified.
- Correlation headers can become a trust bypass → replace at the edge and keep the app listener inaccessible to untrusted clients in that profile.

## Migration Plan

C01 problem types and validation locations stay stable. Rollback removes C02 profile support and leaves C01’s direct buffered behavior; no state migration is required.
