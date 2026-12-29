# Proposal

## Why

A help-desk client polling shared ticket categories should avoid retransferring unchanged reference data without exposing personalized tickets. [RFC 9111](https://www.rfc-editor.org/rfc/rfc9111.html) describes HTTP cache behavior for this workflow.

## What Changes

- Add explicit HTTP policy and conditional GET for eligible public reference reads, and no-store for all sensitive responses including private tickets and C06 streams.
- Prove authorization precedes protected revalidation; add a runnable catalog example and `docs/core/http-caching.md`.

## Capabilities

### New Capabilities
- `http-cache-policy`: response caching and conditional GET policy.

### Modified Capabilities

None.

## Impact

Depends on M1 authorization and lifecycle, C01/C02 response contracts, and C06 actual streams. Does not add an application cache, provider caching, idempotency or B06. Independent exact-head review and proxy fixture replay gate the PR.
