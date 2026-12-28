## Why

BloodAPI must know which parts of [Blood's HTTP stack](https://github.com/anomalyco/blood/tree/v0.0.25/pkg/http) it can rely on before freezing public contracts. The candidate's `ApiContract.openapi()` emits summary metadata, which is not evidence that typed request and response schemas match runtime behavior.

## What Changes

- Add a reproducible candidate pin and an isolated support-triage compatibility fixture. Do not ship a BloodAPI package in this change.
- Test typed routing, schema extraction, recoverable input failures, policy composition, and streaming through a real proxy on the candidate.
- Publish runnable example commands and an evidence matrix that distinguishes passed, failed, and untested cases. A blocked upstream capability blocks dependent product work, not unrelated work.

## Capabilities

### New Capabilities

- `blood-toolchain-qualification`: Verify and record the upstream compatibility evidence required by [M0](../../../SPEC.md#6-delivery-sequence).

### Modified Capabilities

None.

## Impact

The spike adds development and CI fixtures, a developer compatibility guide, and an example index entry. The framework API and production support remain unchanged. The initial candidate is v0.0.25; a pin change requires rerunning the same evidence checks.
