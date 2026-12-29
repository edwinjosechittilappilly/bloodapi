# Tasks

Parent: `bloodapi-97n.16` (B03); planning `bloodapi-97n.37`. Create/link task beads after plan approval; B03a awaits B02b and an approved authority/write-boundary decision.

## 1. B03a agent-action-proposals PR

- [ ] 1.1 Register a typed queue-change function with version, policy and budgets; implement deterministic proposal creation and immutable normalized fields, exact resource revision, requester, permitted reviewer and expiry, persist waiting state across worker restart. Verify unknown tool and malformed arguments are refused, no arbitrary tool use, and no model credentials are required.
- [ ] 1.2 Enforce scoped current reviewer identity/permission, version and expiration for review; test denied, expired, changed, repeated and cross-tenant/unauthorized attempts with no write and distinct denial/expiry reasons. Demonstrate revocation and failure closed on policy outage.
- [ ] 1.3 Add runnable support-triage proposal scenario and `docs/batteries/agent-proposals.md` with exact request, waiting proposal response, unauthorized/stale Problem Details and observable unchanged ticket. Independent clean-checkout reviewer executes deterministic restart and negative cases against the real supported store and matches output to the guide.

## 2. B03b approved-agent-actions PR

- [ ] 2.1 After B03a, atomically consume approval, record action ID and reviewed revision and enqueue continuation; kill/restart immediately before and after commit and before invocation, test concurrent/repeated approvals, fencing and exact action binding with no duplicate write.
- [ ] 2.2 Reauthorize immediately before effect, order cancellation against execution claim, enforce atomic ticket-revision compare-and-write, and exercise permission revocation, pre-claim cancellation, post-claim outcome, intervening reassignment and unauthorized resource. Confirm each refused case leaves the ticket unchanged.
- [ ] 2.3 Exercise crash after downstream commit before acknowledgement using the real documented boundary: stable action dedupe or verified non-execution permits retry; otherwise unknown outcome and authorized reconciliation without terminal-run rewrite. Record no exactly-once or rollback claim.
- [ ] 2.4 Extend runnable support-triage example and add `docs/batteries/approvals.md` showing approval request, action/result response, asynchronous stale-revision failure and unchanged ticket, unauthorized Problem Details, ambiguous outcome and reconciliation, retention and recovery. Independently replay from a clean checkout with a real backend and verify guide output, security failures and links. Qualify an outbound runner only through a separately vetted, explicitly enabled profile; do not rely on a live model.
