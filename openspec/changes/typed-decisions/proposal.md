# Proposal

## Why

Support operators need consistent entitlement-based routing without turning evaluation into a queue write or requiring an AI service. [Lyft's support-platform case study](https://www.langchain.com/blog/lyft-built-a-self-serve-ai-agent-platform-for-customer-support-with-langgraph-and-langsmith) illustrates this industry workflow, not demand for BloodAPI.

## What Changes

- C08 adds an authenticated, tenant-scoped typed decision declaration and pure function evaluator, returning version, outcome and stable reason codes; uncertain facts yield explicit review/abstention.
- Permit an application-supplied typed judgment as an explicit input or seam; never bundle a provider and never turn its failure into an outcome.
- Add a runnable synthetic help-desk fixture, contract documentation, and independent truth-table, isolation and failure gates. Evaluation does not mutate tickets or queues.

## Capabilities

### New Capabilities
- `typed-decisions`: Versioned, pure and authorized decision evaluation.

### Modified Capabilities

None.

## Impact

Depends on C01/C02 and C04's merged contracts and tested authentication, not B01. Extends support-triage and core documentation; no provider credentials or service are required. Rules remain application code; policy engines, mutation, batch and agent tools are out of scope.
