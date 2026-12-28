# Proposal

## Why

Support integrations need a contract they can use to generate a client without maintaining a separate description of how to create a ticket. Blood v0.0.25 binds typed operations, but its native OpenAPI summary omits schemas and its native reply can violate a declared constraint.

## What Changes

- Introduce an installable BloodAPI typed HTTP package with one operation declaration for routing, binding, access classification, and OpenAPI 3.1.
- Fail registration on ambiguous routes, duplicate operation IDs, and unsupported contracts. Validate input before service entry and buffered structured output before emission.
- Ship a runnable support-ticket example, a generated Python client check, and a guide linked from the docs index.
- Keep identity enforcement, general Problem Details mapping, edge/parser refusals, quotas, and streaming out of this change. The example uses synthetic data on a loopback listener and does not establish production readiness.

## Capabilities

### New Capabilities

- `typed-http-contracts`: Declare, serve, and describe typed buffered HTTP operations with a shared contract.

### Modified Capabilities

None.

## Impact

C01 in `SPEC.md`; establishes the buffered operation seam that C02 and later core modules build on. The runtime remains Blood-only. OpenAPI validator and generator run in development and CI only. Existing compatibility probes remain separate and continue to report upstream gaps.
