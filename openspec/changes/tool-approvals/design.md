# Design

## Context

B03 builds on B02b run state, fenced claims and scoped event recovery. SPEC requires a distinct approval authority/write-boundary decision, not a provider choice. The current support example is a proposed scenario rather than proof of implemented action execution.

## Goals / Non-Goals

**Goals:** Persist an immutable, typed proposal and enable a specific authorized human to approve it once; survive crashes without authorizing a changed action or stale resource.

**Non-Goals:** General agent runtime, automatic tool discovery, arbitrary network/shell/browser access, model provider dependency, exactly-once external effects or rollback.

## Decisions

- Register named typed functions explicitly with version, argument schema, permissions and budgets. A deterministic application function can propose a queue change; untrusted model output, if later integrated, is merely a proposal. Reject unknown tools and invalid parameters. Server injects tenant, requester, execution identity and credentials; callers cannot grant these.
- Persist immutable normalized arguments, tenant/run, stable proposal/action ID and version, tool/version, requester, allowed approver identity or resolved authority, expiry and reviewed ticket revision. Any modification produces a new proposal/version and invalidates previous approvals. An authorized reviewer sees precisely those fields before deciding. Recheck tenant/resource and reviewer authorization, identity, version, expiry and state for each submission; deny or expire a waiting run with distinct reason codes.
- In one transaction consume the approval, record the exact stable action ID and reviewed revision, and enqueue continuation; crash before invocation recovers this record, never a second authorization. Approval is not a blanket capability. Reauthorize current requester/execution principal and resource immediately before claim/effect, and order claim against cancellation. The ticket write must atomically compare its revision to the reviewed revision. An intervening update rejects the action rather than overwriting it.
- Retrying external effects is allowed only with a stable downstream deduplication key or verified non-execution. After an ambiguous commit, publish unknown outcome and pause for authorized reconciliation; reconciliation may update the action record without rewriting a terminal run. No blind retry or exactly-once/rollback claim. Limits cover wall time and tool calls, and model/token budgets if a separately configured provider is used.
- Local app functions are the reference boundary. A remote runner/delegation is not enabled by B02 or B03: require a separately vetted profile, explicit least-privilege egress and credentials, compatible revision and deduplication semantics before supporting it. Do not use external models for deterministic acceptance.

## Risks / Trade-offs

The selected storage and approval authority remain prerequisites for implementation, not tacit design decisions. Revocation between approval and execution blocks the action; downstream stores without atomic revision checks cannot implement the supported write. Long-lived records require documented retention/deletion and restore reconciliation. A provider or service outage must not grant authority.
