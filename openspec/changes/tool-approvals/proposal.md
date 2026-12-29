# Proposal

## Why

A helpdesk supervisor must review the precise queue assignment a support agent proposes even if the worker restarts, without a stale approval overwriting a reassignment. [LangSmith human review](https://docs.langchain.com/langsmith/add-human-in-the-loop) illustrates this industry workflow, not proven product demand.

## What Changes

- B03a persists an explicitly registered typed queue proposal and authorized review state across restart; denial, expiry and unauthorized decisions do not invoke a write.
- B03b atomically consumes a bound approval, records the action and reviewed revision, and enqueues continuation; identical authorized retries return the original decision/action while conflicting decisions are rejected. Reauthorize the actual deciding supervisor and execution principal, and enforce the current worker fence and reviewed revision at the local write boundary.
- Bound time and calls; expose uncertain external outcomes and reconciliation instead of promising rollback or exactly-once execution. No autonomous arbitrary tool, shell, browser or network execution.

## Capabilities

### New Capabilities
- `tool-approvals`: scoped review and execution of explicitly registered typed actions.

### Modified Capabilities
- None.

## Planned support wire example

Illustrative contract to implement and independently verify, not current behavior. An authorized supervisor reads `GET /runs/r-1/proposals/p-1` and receives `200` with `{"proposal_id":"p-1","version":1,"action":"assign_queue","tool_version":"1","arguments":{"ticket_id":"t-17","queue":"billing"},"requester":"agent-1","approver":"supervisor-1","resource_revision":7,"expires_at":"2030-01-01T12:00:00Z"}`. The `tool_version` is bound to this action and proposal version.

```http
POST /runs/r-1/proposals/p-1/approvals
Authorization: Bearer fixture-supervisor
Content-Type: application/json

{"proposal_version":1,"decision":"approve"}
```

A valid approval returns `202` and `{"decision_id":"d-1","action_id":"a-1","status":"queued"}`. If that response is lost, an identical retry by the currently authorized same supervisor returns the same decision and action IDs; a conflicting decision is rejected. After restart, an authorized action at revision 7 changes the ticket exactly once. If the revision is no longer 7 at execution, `GET /runs/r-1/actions/a-1` returns `200` and `{"action_id":"a-1","status":"failed","reason":"stale_resource"}`; the ticket remains unchanged by this action. A cross-tenant reviewer receives a concealed response before an approval can be consumed:

```http
HTTP/1.1 404 Not Found
Content-Type: application/problem+json
X-Request-Id: 00000000000000000000000000000404

{"type":"urn:bloodapi:problem:not-found","title":"Not Found","status":404,"requestId":"00000000000000000000000000000404"}
```

The problem example follows the current C02 correlation format.

## Impact

Planning bead `bloodapi-97n.37`; implementation parent `bloodapi-97n.16`. B03a depends on B02b and an approval authority/write-boundary decision; B03b depends on B03a. An optional model can propose but is not required: the reference path uses deterministic app proposals. Any outbound runner/delegation requires separate vetting, egress policy and explicit enablement, not implied by basic runs or approval. No provider is selected here.
