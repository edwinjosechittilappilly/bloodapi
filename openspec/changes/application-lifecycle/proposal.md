# Proposal

## Why

A rolling deploy should stop admitting support exports without dropping work already accepted. The M0 replay showed that Blood's native drain can still admit a request on a socket accepted before drain.

## What Changes

- Add an application lifecycle with route groups, deterministic middleware ordering, startup/shutdown and scoped dependency ownership.
- Expose liveness and readiness; enforce explicit admission, header/body/time bounds, and trusted-proxy and CORS configuration.
- Ship a replayable support export with sample commands, inputs, expected outcomes and a linked guide.

## Capabilities

### New Capabilities

- `application-lifecycle`: readiness, admission, request scope and bounded graceful shutdown.

### Modified Capabilities

None.

## Impact

C03 in [SPEC.md](../../../SPEC.md), building on C01 routing and C02 safe errors. C04 identity, C05 quotas, C06 streaming and production throughput remain separate gates.
