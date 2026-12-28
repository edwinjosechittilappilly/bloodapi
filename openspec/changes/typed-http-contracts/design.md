# Design

## Context

The [M0 evidence](../../../docs/compatibility/blood-toolchain.md) shows that Blood v0.0.25 preserves `EndpointContract` metadata but its summary renderer drops bindings, schemas, and errors. The real-socket guard proves pre-emission validation and the application JSON syntax error seam; it reparses bodies and replies and is not a product implementation.

## Goals / Non-Goals

- Keep the public declaration and handler shapes independent of Blood reactor internals. Keep the pinned toolchain seam replaceable without changing call sites.
- Support buffered operations. Do not alter parser refusals, build a general Draft 2020-12 engine, or claim identity enforcement, transport resource bounds, worker scheduling, or retries.

## Decisions

1. **Freeze registrations before opening the listener.** A BloodAPI typed registrar owns each operation's ID, method, path, access policy, binding descriptors, and typed handler adapter. Build the Blood route and the OpenAPI operation from the same validated registration. Reuse public Blood router and Exchange interfaces, not the native OpenAPI summary. Reject conflicts and unsupported declarations during registration instead of choosing a winner from registration order. Register two independent routes in acceptance to distinguish the design from a one-route wrapper.
2. **Treat typed JSON and published constraints as one contract.** Derive schema shape and wire names from the DTO's `std.Json`/`std.JsonSchema` implementations; attach additional constraints via BloodAPI at the typed binding or result declaration. Compile only the supported schema subset into validators at startup; reject an unsupported or non-aligned contract instead of silently publishing it. Use the same compiled constraints to enforce input and output and to emit OpenAPI. Start with buffered object and scalar values (including `minLength`); document the exact keyword and shape support. JSON syntax classification is distinct from DTO conversion. Prefer decoding an already parsed value where Blood supports it; do not use parser message text as a classification API.
3. **Validate before handler entry or response emission.** Input binding emits stable error records with JSON Pointer or parameter location and wire name. Validate the buffered DTO representation before emitting success; if an error needs to cross the seam, construct a new Problem Details response from safe fields rather than editing the rejected payload. C02 can extend status and parser error handling without replacing operation declarations. An invalid result does not roll back handler side effects; the synthetic example is not a retry-safe persistence template.
4. **Use independent consumers.** Pin `openapi-spec-validator==0.7.2`, `openapi-python-client==0.26.2`, and a Draft 2020-12 reference validator (`jsonschema==4.25.1`); hash-lock test-only transitive dependencies. A synthetic OpenAPI 3.1 smoke test validated and generated a `422` branch parsing `application/problem+json`. Generate again from the actual emitted document without patching output, and run the client over loopback. Compare runtime constraint results with the reference validator; assert literal wire expectations independently. Run Blood v0.0.25 on macOS 15 arm64 and Ubuntu 24.04 x86-64, with Python 3.12 for client tooling. Keep native negative controls.

## Risks / Trade-offs

- Blood descriptor and derivation changes → confine adaptations to the registrar/renderer and replay pinned candidates before raising compatibility claims.
- Schema promises outrun typed codec semantics → require startup rejection of unsupported bindings and schemas; test schema and wire behavior independently and include Unicode constraint fixtures.
- A rejected success looks safe to retry → document the side-effect boundary and do not advertise automatic retry or transactional rollback.
- Application errors are confused with parser refusals → C01 classifies complete, matched buffered representations. C02 owns full Problem Details policy, request correlation, and refusals the reactor produces before dispatch; C03 owns configurable transport limits. Default log and response redaction use test-only canaries, not real request data.
- Unenforced protection is advertised → require explicit public opt-in in C01 and reject every other policy at startup. Do not emit an authentication scheme until C04 supplies an enforcement adapter.

## Migration Plan

No existing package consumers. The native compatibility harness remains unchanged as a negative control. The new example is independently installable from a clean checkout. Reverting the C01 change removes the first core package and example without a data migration.
