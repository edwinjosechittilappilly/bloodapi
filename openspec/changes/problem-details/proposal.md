# Proposal

## Why

Ticket integrations need stable, machine-readable failures to distinguish a bad payload, an authorization error, or a state conflict from a server fault. C01 covers matched buffered operations but Blood v0.0.25 emits plain text for native parser refusals before application dispatch.

## What Changes

- Provide one RFC 9457 Problem Details contract with stable type URIs, HTTP status mapping, safe field errors and request correlation.
- Normalize errors from typed ticket intake and demonstrate mapping for malformed requests and transport limits at the advertised ingress. Preserve required protocol headers such as applicable authentication challenges.
- Provide a runnable support-triage failure matrix, example responses, and a linked developer guide. Verify no handler entry on rejected input and no sensitive data in failure responses or default logs.

## Capabilities

### New Capabilities

- `problem-details`: Consistent safe errors and correlation across application and advertised HTTP ingress.

### Modified Capabilities

None. Existing C01 types and validation field locations remain compatible.

## Impact

[C02](../../../SPEC.md) builds on the buffered C01 package. The edge/parser mapping must be qualified before declaring C02 complete. Identity verification and state persistence still belong to their own slices; the example only exercises their typed failure outcomes.
