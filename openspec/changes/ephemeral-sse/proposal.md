# Proposal

## Why

Support operators need progress during long exports instead of an apparently stalled dashboard; the [OpenAI streaming guide](https://developers.openai.com/api/docs/guides/streaming-responses) illustrates incremental delivery. C06 requires observable, cancellable and bounded ephemeral delivery, not durable run replay.

## What Changes

- Add typed progress, final success and terminal error SSE with bounded producer and lifecycle ownership.
- Qualify the real listener and reference proxy and ship a runnable support export and `docs/core/streaming.md`.

## Capabilities

### New Capabilities
- `ephemeral-sse`: bounded, cancellable typed ephemeral event streams.

### Modified Capabilities

None.

## Impact

Depends on M1 including C03–C05 and a live-qualified M0 stream seam. Existing M0 no-store alternate head is evidence for a probe, not proof of complete product behavior. No durable replay or model provider. Independent exact-head review and proxy fixture replay gate the PR.
