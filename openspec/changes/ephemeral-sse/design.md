# Design

## Context

`src/http/dispatch.blood` accepts only buffered `.Reply` success and rejects other outcomes; C06 needs a deliberately typed streaming dispatch seam, not a claim that that path already supports streaming. The M0 `compat/stream_README.md` records Blood v0.0.25 built-in `SseWriter.from_response` overwrites cache headers with `no-cache`; an alternate public response head retained `no-store` through nginx and observed early progress, disconnect release, bounded 4 KiB queue overflow and drain EOF. These are fixture observations, not full C06 product qualification or a terminal success. Live qualification here means a real pinned Blood listener and nginx proxy, not a provider or synthetic pass.

## Goals / Non-Goals

Support bounded ephemeral non-model export progress with C03/C05 ownership and C04 authorization. Durable runs, event replay, resume and transparent retry are excluded.

## Decisions

Create a response-head path preserving `text/event-stream` and literal `no-store`, then the native streaming primitives only if real-socket qualification proves flush, cancel and cleanup. Do not use the known no-cache writer unchanged. Perform validation and required admission before producer startup and headers; map pre-head failures to C02. After head, encode a bounded typed error when writable, otherwise close; never emit success following an error. Validate final result before serializing a distinct final event; progress is not a result. Enforce per-stream byte/event and queue bounds, bounded single-event size, backpressure, heartbeat, total/idle deadlines and cancellation propagation. Ownership releases only after producer and transport cleanup complete; use C03 drain deadline, reject new streams, cancel/join active producers, and report incomplete EOF if delivery of error is impossible. If pinned runtime cannot prove this, block qualification rather than simulate cancellation or hide the direct no-cache failure.

Example: `GET /tenants/acme/exports/42/events` returns `200`, `Content-Type: text/event-stream`, `Cache-Control: no-store`, then `event: progress\ndata: {"completed":1}\n\n` and, after validation, `event: complete\ndata: {"count":2}\n\n`. Unauthorized pre-head request gets 401/403/404 C04 Problem Details. A timeout after progress may send `event: error\ndata: {"code":"deadline_exceeded"}\n\n`; absent delivery, EOF is incomplete.

C04 authentication and tenant/resource authorization and C03/C05 readiness, quota and reservation are mandatory before both producer invocation and response-head commit, not merely best effort. Revocation, cross-tenant requests, quota exhaustion and unavailable admission must leave producer call count zero. Extend the single C01 operation declaration so generated OpenAPI declares the actual `text/event-stream` response and typed event contract; do not duplicate route metadata.

## Risks / Trade-offs

Proxy buffering can hide progress and a stalled socket can prevent error delivery. Test actual event timing, no-store, bounded memory and cancellation on both sides of the proxy; don't infer final success from EOF. Runtime trap remains a process-wide failure, not a recoverable event guarantee.
