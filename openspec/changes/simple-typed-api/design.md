# Design

## Context

Blood's `@derive(http.Api)` already owns route annotations, parameter decoding, generated clients and handler dispatch. BloodAPI's public `Operation`, `dispatch_correlated`, `bind` and `openapi` provide contract checking, but the app currently writes its own wrapper that binds those pieces together.

## Goals / Non-Goals

**Goals:** Aim for a small stateless typed GET/POST example consisting of DTOs, annotated service and implementation, and a short `main` supplying its app and calling the public package. Validation and OpenAPI use exactly the same operation inventory.

**Non-goals:** Replace Blood's route annotations, implement a compiler derive, introduce untyped/dynamic request handlers, or put protected/SSE apps behind public convenience defaults.

## Decisions

1. Keep `@derive(http.Api)` so route names and bindings remain native Blood. Provide a named endpoint helper that accepts the generated contract and creates a typed public `Operation`; no positional indexing in consumer examples. Prefer this form over adding a second `app.get` handler registry that would duplicate Blood's route and parameter semantics.
2. Provide `bloodapi.serve(operations, port)` over `http.App`. The package owns the Exchange adapter, worker/pipe/SSE defaults, checked dispatch, and loopback bind. Catch incomplete or inconsistent registration against the app router before opening a socket. Existing `bind` and `dispatch` retain their behavior for advanced profiles.
3. Bind the checked middleware to the actual method and registered route pattern; use precomputed generated OpenAPI for `GET /openapi.json`. This one transport endpoint is not an application operation. Reject ambiguous app routes up front; never accept an undeclared private/authenticated route through the public entrypoint. Use existing Problem Details and request ID policy for ordinary route failures and checked handler errors.
4. Verify with two independent demonstrations: focused native tests of success, checked errors, missing or overlapping registration and automatic document; clean consumer project with a frozen Git pin, real HTTP requests from the guide, and no local framework sources. Preserve the original Hello Ticket folder and keep the long setup in an advanced walkthrough.

## Risks / Trade-offs

Body validation still requires JSON and JSON Schema derives, like a typed model in FastAPI. The concise default targets supported buffered JSON operations, not streaming or custom handler error schema behavior. Learn the public startup seam before considering an additional callback style. Do not advertise sample code until the pinned compiler builds its exact bytes and its wire output matches the guide.
