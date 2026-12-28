# Tasks

Tracked in Beads: epic `bloodapi-97n.4`; close code-changing beads after their PR merges.

## 1. Registration and startup

- [x] 1.1 Qualify generated DTO schemas and typed registration through public router/Exchange APIs on both pinned targets. Use two operation declarations with distinct DTO shapes and check schema shapes against literal expectations. Fail the gate if either target cannot build it; do not substitute the native summary.
- [x] 1.2 Build an installable Blood package and operation registrar. A clean consumer exercises two routes, repeated IDs, overlapping templates, distinct methods on the same path, and unsupported declarations and access policies. Add registration and access-policy sections to `docs/core/typed-http.md`.

## 2. Typed HTTP behavior

- [x] 2.1 Implement path, query, header, and buffered JSON bindings. Exercise malformed JSON, unsupported media, header case, repeated singletons, and per-location validation failures including Unicode length. Check exact problem types, titles, codes and locations, no handler entry, and no rejected canaries in replies or logs. Add the error contract to the guide and runnable example.
- [x] 2.2 Validate documented structured replies against their serialized JSON before emission. Check a redacted `500`, canary absence in response headers/body and default logs, and literal success status/media type. Compare supported constraints with the reference validator, including a multibyte code point at the length boundary. Document the schema subset and side-effect boundary.

## 3. OpenAPI and generated consumer

- [x] 3.1 Render deterministic OpenAPI 3.1 from the registrations and compare output after reversing their order. Hash-lock validation and generation dependencies, validate the actual document independently, generate an unmodified client, and use it to parse a success and a typed validation problem. Link the example and guide from the docs and examples indexes.
- [x] 3.2 From a clean consumer, run the linked commands and complete the C01 matrix on the pinned macOS and Linux targets. Compare published payloads and status/media types with independent wire fixtures. Keep the native controls visible and record verifiable checks in the PR. Evidence: GitHub Actions run `52350260066` at `fba3b55477`.

## Workflow follow-up

- Review the final head with an independent model vendor. Apply findings, require green CI, and merge the C01 PR.
- Close implementation beads after merge and archive the completed OpenSpec change.
