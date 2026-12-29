# Proposal

## Why

A shared help desk must authenticate agents and restrict every ticket operation to the resources they can access, without telling another tenant whether a ticket exists. BloodAPI needs a supported authentication boundary and a fail-closed policy service before it can expose quotas, decisions, or agent tools on behalf of tenants.

## What Changes

- Introduce protected-by-default route policy, explicit public routes, and a typed authenticated principal.
- Qualify one isolated authenticated gateway profile using a vetted bearer verifier. Strip inbound identity assertions and accept only the verified identity written by the gateway over its private application listener. Direct listeners never trust identity headers.
- Resolve roles to permissions and authorize every resource operation using the authenticated principal and the selected tenant. Keep remote verification and application authorization separate.
- Add a support ticket read, update, and list example with same-tenant requests, stale and rejected credentials, revoked permissions, cross-tenant refusals, and service failure.

## Capabilities

### New Capabilities

- `tenant-authorization`: verified identity, explicit public access, and tenant-scoped permission enforcement.

### Modified Capabilities

None. Existing source-preview examples retain their isolated fixture profiles; the protected profile is opt-in at application construction and denies undeclared operations by default.

## Impact

Route metadata, Problem Details, ingress configuration, support-triage examples, docs, and qualification CI. No custom token-signature code, end-user session management, or cross-tenant administration.

See the [authenticated ingress candidate research](../../../research/c04-authenticated-ingress.md) for provider options and [transport security and token lifecycle](../../../research/pqc-and-token-lifecycle.md) for hybrid TLS evidence and issuer-backed renewal checks.
