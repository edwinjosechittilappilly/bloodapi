# Meter a protected ticket decision

This replay combines tenant authorization, weekly usage, and the versioned routing decision behind the same private Blood listener. It uses synthetic tickets and credentials. It does not call a model, change a ticket, or claim a production deployment.

## Run the replay

Use Blood 0.0.28 on Ubuntu 24.04 x86-64. Install the tools listed in the [authenticated ingress example](../../examples/support-triage/auth-edge/README.md#run-the-replay). From the repository root:

```sh
BLOOD=blood BLOODAPI_PROTECTED_CORE=1 sh examples/support-triage/auth-edge/protected-replay.sh
```

The replay creates disposable issuer clients, forwards verified requests through nginx to a private Unix socket, and cleans up on exit. The reference gateway replaces caller-supplied identity headers. `X-Tenant-ID` selects a tenant; it does not grant access. The Blood app checks the current grant and the selected ticket before admission. Only admitted work is charged, and the quota check rechecks current authority at debit.

## Check the outcomes

The replay sends `POST /decisions/ticket-routing/evaluate` with a synthetic bearer token, `X-Tenant-ID: acme`, and `{"ticket_id":"t-17"}`. The first authorized request returns:

```json
{"outcome":"route","queue":"billing","reason":"active_billing_entitlement","decision_version":"1"}
```

Query `/tenants/acme/usage/self?route=evaluate` to read your own usage without charging it. After this call, the fixture returns `used: 1` and `remaining: 0`, with a reset at Monday 00:00 UTC. An exhausted request returns `429` with an integer `Retry-After`. It calls neither the evaluator nor the judgment dependency. Another authorized tenant can still evaluate its own `t-17`; the same ticket ID does not share facts or quota between tenants.

| Request | Result |
| --- | --- |
| Missing or invalid bearer credential | `401` |
| Missing or duplicate tenant selector after authentication | `422` |
| Ticket absent or inaccessible to the authenticated caller | Matching `404` problems, apart from their request IDs |
| Known weekly exhaustion | Correlated `429` and `Retry-After` |
| Verification unavailable | Correlated `503`, not a quota exhaustion response |

Exports and decisions use different meter keys. [Local quotas and overload](limits.md) covers the separate execution capacity limit and why it returns `503`. [Protected routing decisions](decisions.md) covers the versioned rules and judgment errors. These are single-replica reference routes; shared counters, SSE, and the optional batteries have separate qualification gates.
