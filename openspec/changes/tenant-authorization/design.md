# Design

## Context

The C02/C03 replay already uses nginx and a Unix socket in a `0700` directory. Its correlation and forwarding metadata do not authenticate a caller. Reuse that isolation rather than introducing a second transport boundary.

## Goals / Non-Goals

Protect a minimal ticket API under the existing trusted ingress architecture; preserve typed validation, Problem Details, and health semantics. No homemade JWT parser or signer, broker-managed roles, browser sessions, or bearer forwarding to application handlers.

## Decisions

1. **Gateway verifies; application authorizes.** Qualify nginx `auth_request` with an established OAuth 2.0 bearer introspection verifier backed by a real issuer. Choose and pin the adapter and CI profile in Bead `bloodapi-97n.7.1`. Require active status, the pinned issuer and audience, valid expiration, and enforcement of token class and `nbf` where used by that issuer contract. Apply a bounded upstream timeout. Map timeout, malformed results and verifier 5xx to `503` with zero application requests; do not map ordinary application 500s to 503. A deterministic verifier double alone does not qualify the supported profile.
2. **One canonical assertion.** Disable forwarding client headers by default on the application proxy and forward only the profile's declared request headers. Overwrite `X-BloodAPI-Subject` from the authentication subresponse; never forward inbound identity headers, `Authorization`, or underscore variants. Public routes omit the assertion. The app and gateway run under a dedicated service UID in the fixture profile; a socket inside its `0700` directory is inaccessible to other UIDs. Same-UID software is in the boundary and must be trusted. Direct bindings never enable assertion trust. Require a unique, non-empty, bounded canonical subject. This is a single-issuer listener: verifier and application share one pinned issuer setting, and that configuration—not a client or gateway header—names the issuer in grant keys. Do not claim multi-issuer support. A refused partial upload must not acquire an execution slot on either qualified platform.
3. **Policy and storage scopes.** The route policy inventory defaults to protected, and boot rejects unresolved permission references. Explicit public endpoints include only declared routes such as health. Use the validated `/tenants/{tenant_id}` route parameter as the requested scope, never as evidence of membership. Application policy resolves current grants for `(issuer, subject, tenant)`. Repository lookups and writes carry tenant and resource scope in the query itself; a mutation uses the same consistency boundary as its authorization predicate. Lists must scope rows, counts and cursors before pagination. No grant cache: the first request after acknowledged revocation must observe it.
4. **Errors that do not disclose resources.** Missing or invalid credentials return `401` with a Bearer challenge. Granted tenant membership but missing route permission returns `403` before a resource lookup; missing tenant membership, resources outside the authorized scope, and absent resources return the same `404` problem shape except request IDs. Use one tenant-scoped lookup rather than a global existence check followed by a denial. Authorization source outages return `503`, not an empty success. Correlated denial events record policy outcome and route ID, not credentials, raw assertions or resource identifiers.

## Risks / Trade-offs

- Auth subrequests can differ by nginx build and deployment → qualify the exact admission path and isolate the upstream socket; keep the profile unsupported if an integration or isolation gate fails.
- Revocation between authorization and mutation → check within the operation's consistency boundary and replay a revocation case.
- Role labels are application data → map to permissions server-side; never take a tenant, role or identity from a client header.

## Migration Plan

Add an explicit protected profile alongside the existing local fixtures. A missing verifier prevents the protected route set from starting or makes those routes return `503`; `/health/live` may continue on the running process, and `/health/ready` reports `503`. Rollback withdraws the protected routes until a verified profile is restored; it never switches to a direct preview or header-only authentication. The support example holds synthetic grants and tickets in memory and shares one consistency boundary for each authorization and operation. Durable grant storage is application-owned and not necessary for this C04 example; no migration is shipped.
