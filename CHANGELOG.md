# Changelog

This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- A standalone, Git-pinned Quick Start with typed `get`, `post`, and `serve` calls ([#95](https://github.com/edwinjosechittilappilly/bloodapi/pull/95), [#98](https://github.com/edwinjosechittilappilly/bloodapi/pull/98)). The explicit Hello Ticket walkthrough is still available.
- The protected Ticket Desk browser example with issuer login, tenant isolation, validation, weekly quotas, OpenAPI, and logout ([#97](https://github.com/edwinjosechittilappilly/bloodapi/pull/97)).
- Two standalone Blood-rendered apps: [Catalog Browser](examples/catalog-browser/README.md) for public HTTP revalidation and [Library Holds](examples/library-holds/README.md) for form and JSON request validation.
- Protected ephemeral export streams and conditional catalog reads. Tickets recheck current authorization before revalidation, and shared caches cannot reuse protected ticket or stream responses ([#94](https://github.com/edwinjosechittilappilly/bloodapi/pull/94), [#101](https://github.com/edwinjosechittilappilly/bloodapi/pull/101)).
- An opt-in read-only MCP queue lookup for the pinned `2026-07-28` protocol, verified with the official TypeScript SDK through the private gateway ([#100](https://github.com/edwinjosechittilappilly/bloodapi/pull/100)).
- Synthetic prompt classifications stream progress and a validated final result through the private gateway. They share the JSON route's quota and use no live model provider ([#109](https://github.com/edwinjosechittilappilly/bloodapi/pull/109)).
- An optional [protected queue catalog replay](docs/batteries/application-cache.md) uses one PostgreSQL 17.12 primary and two BloodAPI replicas. The cache stores only named synthetic queue responses and rechecks authorization and generation on each lookup.
- A [synthetic signed webhook inbox replay](examples/support-triage/webhook-inbox/README.md) checks duplicate delivery, rejection, process crashes around commit, sealed restore, retention, and schema upgrade ([#119](https://github.com/edwinjosechittilappilly/bloodapi/pull/119), [#121](https://github.com/edwinjosechittilappilly/bloodapi/pull/121), [#124](https://github.com/edwinjosechittilappilly/bloodapi/pull/124), [#125](https://github.com/edwinjosechittilappilly/bloodapi/pull/125)).
- The [synthetic Redis quota replays](examples/support-triage/shared-limiter/authority/README.md) check atomic debits, same-primary restart, and one shared export allowance across two authenticated replicas. They exercise `429` exhaustion and `503` before work starts. The shared limiter remains a test fixture ([#120](https://github.com/edwinjosechittilappilly/bloodapi/pull/120), [#122](https://github.com/edwinjosechittilappilly/bloodapi/pull/122), [#133](https://github.com/edwinjosechittilappilly/bloodapi/pull/133), [#134](https://github.com/edwinjosechittilappilly/bloodapi/pull/134)).
- An [offline evaluation corpus](examples/support-triage/prompt-evaluation/README.md) freezes 200 labeled synthetic messages for a future live prompt profile. No provider was called or evaluated ([#123](https://github.com/edwinjosechittilappilly/bloodapi/pull/123)).

### Changed

- The source preview pins Blood `0.0.30`. Use the matching official compiler archive and bundled standard-library store. The [preview guide](docs/releases/preview.md) shows how to verify the archive and return to a previous revision.

## [0.1.0-alpha.1] - 2026-12-29

First source preview candidate; this entry does not imply that a tag or release has been published.

### Added

- Typed HTTP operations and generated OpenAPI contracts ([#4](https://github.com/edwinjosechittilappilly/bloodapi/pull/4)).
- Problem Details responses with request IDs ([#6](https://github.com/edwinjosechittilappilly/bloodapi/pull/6)).
- A generated Blood client and live OpenAPI validation ([#29](https://github.com/edwinjosechittilappilly/bloodapi/pull/29)).
- A standalone Hello Ticket example showing calls from Blood ([#18](https://github.com/edwinjosechittilappilly/bloodapi/pull/18)).
- Blood-built public documentation ([#27](https://github.com/edwinjosechittilappilly/bloodapi/pull/27)).

### Qualification evidence

- Readiness, receive limits, and graceful shutdown were replayed with a real listener ([#37](https://github.com/edwinjosechittilappilly/bloodapi/pull/37)).
- The private ingress fixture verified OAuth token renewal and revocation ([#32](https://github.com/edwinjosechittilappilly/bloodapi/pull/32)). It does not provide tenant authorization or qualify production ingress.

### Known limitations

- This is a source-only preview candidate, pinned to Blood 0.0.25; it is not a package registry or binary release. APIs may change between previews.
- Preview qualification does not establish stable API or production support. Stable and production release gates remain in [SPEC.md §7](SPEC.md#7-release-decision); optional batteries and deployment profiles are not qualified by this preview.
- There is no earlier published preview tag to roll back to for this first cut. Retain a known-good source revision and its Blood pin when evaluating the candidate.
