# Proposal

## Why

Support catalog readers need less repeated upstream work without stale or cross-tenant results; import operators need a quota shared across replicas. [Redis cache invalidation](https://redis.io/docs/latest/develop/reference/client-side-caching/) and [Envoy global rate limits](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/other_features/global_rate_limiting) illustrate the workflows, not demonstrated demand.

## What Changes

- B06 proposes separately qualified bounded application caching and atomic shared quota adapters, including freshness, authorization and outage guarantees.
- Planning bead `bloodapi-97n.38`; feature `bloodapi-97n.19`. Cache requires C04/C07 and a freshness decision; limiter requires C05 and an atomic-backend decision. Separate B06a/B06b PRs.

## Capabilities

### New Capabilities
- `application-cache`: scoped and explicitly invalidated reusable reads.
- `shared-limiter`: atomic aggregate quota across replicas.

### Modified Capabilities
- None.

## Impact

Optional backend dependencies, two support examples and guides. Provider prompt caching, idempotency, response caching for sensitive data and durable-run storage remain separate. This is planning only.
