# Proposal

## Why

Support operators need ticket-routing work to survive a disconnected dashboard and worker restart without starting duplicate work. [LangSmith interrupts](https://docs.langchain.com/langsmith/add-human-in-the-loop) illustrates a reviewed, long-lived support workflow; this is an industry analogue, not evidence of BloodAPI demand.

## What Changes

- Add optional B02 durable application runs with atomic acceptance, scoped idempotency, persistent checkpoints, ownership fencing, status, result and explicit cancellation.
- Add bounded authorized event replay and consistent expired-cursor snapshot recovery in the later B02b slice; disconnect only ends the subscription.
- Keep ordinary runs provider-free and free of outbound delegation. Any outbound runner or delegated service must be separately vetted and explicitly configured; B02 neither requires nor authorizes it.

## Capabilities

### New Capabilities
- `durable-runs`: durable, scoped app-run lifecycle and event recovery.

### Modified Capabilities
- None.

## Planned support wire example

Illustrative contract to implement and independently verify, not current behavior:

```http
POST /runs/ticket-routing
Authorization: Bearer fixture-agent
Idempotency-Key: route-17
Content-Type: application/json

{"ticket_id":"t-17"}
```

`202 Accepted` → `{"run_id":"r-1","status":"queued"}`. An authorized identical retry returns `r-1`; the same key with `{"ticket_id":"t-18"}` returns `409` and `{"type":"https://bloodapi.example/problems/idempotency-conflict","status":409}`. After completion, `GET /runs/r-1/result` returns `200` and `{"outcome":"route","queue":"billing","reasons":["active_billing_entitlement"]}` without a ticket write. Exact problem types are proposed, subject to C02 integration.

## Impact

Planning bead `bloodapi-97n.37`; implementation parent `bloodapi-97n.15`. B02a follows C03–C05, C08 and a persistent-storage decision; B02b follows B02a and C06. No storage backend is selected or qualified here. Optional battery only; core remains provider- and database-independent. B03 approvals are a later change, not a prerequisite for a basic read-only run.
