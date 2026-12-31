# Proposal

## Why

Hello Ticket shows one checked request. A browser example should show how the same BloodAPI package fits into a protected app that checks identity and tenant grants before touching tickets or metering work.

## What Changes

- Add a runnable loopback Ticket Desk example with a Blood server, a small same-origin browser UI, and BloodAPI installed as a frozen Git dependency. Keep Hello Ticket and the existing replays unchanged.
- Reuse the pinned Hydra, Oathkeeper and nginx fixture for real sign-in and the private Unix receiver. Sign in with one of two disposable fixture identities; never treat a tenant selector as identity.
- Show the current tenant's ticket, provider-free routing, remaining weekly allowance, and the app's generated OpenAPI inventory. An inline last-response panel explains status, response JSON, and the request ID.
- Link the desk after the small example and from the docs examples index. State what the preview does not prove: production login, persistent tickets, or external providers.

## Capabilities

### New Capabilities

- `protected-ticket-desk-example`: A browser-operated, locally hosted example that consumes BloodAPI as a pinned package and exercises the verified ingress and tenant-aware Core operations.

### Modified Capabilities

- None. This is an example; it does not change framework APIs, existing deployment defaults, or the source-preview release status.

## Impact

A new example, documented loopback authentication flow, focused browser/HTTP acceptance, and links in the README and docs. The qualified existing ingress tooling can be factored where both fixtures need exactly the same launch behavior. No Python, external accounts, production configuration, or publication.
