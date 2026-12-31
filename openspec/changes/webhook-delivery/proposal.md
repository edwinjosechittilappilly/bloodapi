# Proposal

## Why

Support integrations need completion notifications that survive transient failures, while duplicate deliveries must not duplicate ticket updates. [Stripe's webhook guidance](https://docs.stripe.com/webhooks/best-practices) motivates this workflow, not a claim of customer demand.

## What Changes

- B04 adds independently delivered validated durable inbox and transactional outbox slices; it documents at-least-once delivery, retry, authorized replay with observable attempt status and stable consumer deduplication identity, and destination restrictions.
- Planning bead `bloodapi-97n.38`; feature `bloodapi-97n.17`. B04a requires M1 and reviewed storage/webhook decisions; B04b additionally requires B02b. No behavior is implemented by this plan.

## Capabilities

### New Capabilities
- `webhook-delivery`: verified ingestion and durable, controlled outbound delivery.

### Modified Capabilities
- None.

## Impact

Optional persistence, vetted signature integration and HTTPS egress gateway; support-triage fixtures and two battery guides. No bespoke crypto, exactly-once or delivery-order guarantee.
