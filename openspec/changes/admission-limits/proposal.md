# Proposal

## Why

A bulk importer must not starve another tenant's interactive support requests; GitHub's [REST rate limits](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api) illustrate quota isolation for API consumers. C05 provides bounded, accountable local admission without implying a cluster-wide quota.

## What Changes

- Add optional configurable edge abuse controls and application usage allowances by authenticated human or service principal, server-owned tier, tenant and route, separate from per-replica overload and concurrency limits.
- Expose self usage, and deliver a runnable support export example; defer the optional atomic shared Redis adapter to B06b. ChatGPT/Claude-like plan allowances are a product analogy, not a claim about provider internals.

## Capabilities

### New Capabilities
- `admission-limits`: Replica-local request and concurrency admission with explicit ownership.

### Modified Capabilities

None.

## Impact

Depends on C03 lifecycle and C04 authenticated authorization, plus C01/C02 contracts. Affects lifecycle integration, policy, support example and `docs/core/limits.md`; no shared backend or production support claim. Independent exact-head review and focused fixture replay are PR gates.
