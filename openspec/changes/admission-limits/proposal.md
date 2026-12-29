# Proposal

## Why

A bulk importer must not starve another tenant's interactive support requests; GitHub's [REST rate limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api) illustrate quota isolation for API consumers. C05 provides bounded, accountable local admission without implying a cluster-wide quota.

## What Changes

- Add authenticated, tenant/principal/route-scoped request quotas and separate concurrent-work limits, with fail-closed errors and explicit accounting.
- Deliver a runnable two-tenant ticket import and operator guide; defer atomic aggregate quotas to B06b.

## Capabilities

### New Capabilities
- `admission-limits`: Replica-local request and concurrency admission with explicit ownership.

### Modified Capabilities

None.

## Impact

Depends on C03 lifecycle and C04 authenticated authorization, plus C01/C02 contracts. Affects lifecycle integration, policy, support example and `docs/core/limits.md`; no shared backend or production support claim. Independent exact-head review and focused fixture replay are PR gates.
