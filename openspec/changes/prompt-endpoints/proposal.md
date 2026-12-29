# Proposal

## Why

A help-desk integration needs an owned, typed endpoint for classifying ambiguous customer messages without exposing an entire ticket to a model. [Lyft's support-platform case study](https://www.langchain.com/blog/lyft-built-a-self-serve-ai-agent-platform-for-customer-support-with-langgraph-and-langsmith) illustrates support triage as an industry use case, not proven demand for BloodAPI.

## What Changes

- B01a defines an opt-in deterministic classification endpoint, immutable prompt revision, strict typed results, server-owned configuration, safe field projection and distinct failures.
- B01b adds ephemeral streaming only after C06/M2, with partial output never promoted to a result, validated terminal success and no retry after visible output.
- B01c separately qualifies one explicitly selected live provider, retention and egress policy and measured labeled quality, cost and latency; no live credential blocks core or deterministic tests.

## Capabilities

### New Capabilities
- `prompt-endpoints`: Typed, bounded, opt-in prompt invocation and qualification.

### Modified Capabilities

None.

## Impact

B01a depends on M1; B01b additionally depends on C06/M2 and B01a; B01c depends on B01b and a recorded provider/evaluation decision. Uses the existing typed HTTP, auth, quotas and stream contracts, not a provider dependency in core. Registries, automatic publication, cross-provider compatibility, tools and durable runs are excluded.
