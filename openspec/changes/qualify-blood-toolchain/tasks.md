# Blood toolchain qualification tasks

Tracked in Beads: epic `bloodapi-97n.3`. Close code-changing beads after the PR merges; close evidence decisions after acceptance.

## 1. Candidate setup

- [x] 1.1 Pin v0.0.25 and dependencies; verify archive bytes before execution and isolate compiler/standard-library/package paths with an empty initial cache and no automatic switching. Document and run clean installation, bad-digest and stale-lock or conflicting-toolchain cases. (`bloodapi-97n.3.1`)

## 2. Independent probes

- [x] 2.1 Add the support ticket operation with typed route, schema and local policy probes. Run success, malformed JSON, well-formed invalid input, invalid handler output, denial and quota cases; record wire status, schema coverage, handler calls and a subsequent valid request. On a real listener record parser refusal, partial-body reservation release and first request on a preaccepted socket during drain. Document blocked seams and reproduction commands. (`bloodapi-97n.3.2`)
- [x] 2.2 Add the support progress real-proxy fixture in its own path. Verify early flush, literal `no-store`, bounded stalled-reader buffering, active-stream drain, and slot reacquisition after disconnect while normal completion is held. In a compiled child, assert trap exit `101`, stderr and collateral connection loss. Record observed results and blocked seams with reproduction commands. (`bloodapi-97n.3.3`)

## 3. Integration and qualification

- [x] 3.1 Join the fixture checks in candidate CI. Record per-target results and permitted downstream seams, fix the proposed RC benchmark workload, hardware and target thresholds using observed evidence and a reviewed decision, and link the evidence and example from `docs/README.md` and the root README. Verify documented commands from a clean fixture; report production qualification separately. (`bloodapi-97n.3.4`)

## Workflow follow-up

- Track all tasks and review findings in Beads. Complete the OpenSpec items with evidence and close implementation beads after their PR merges.
- Archive the change after its evidence PR merges. Completed fixture tasks do not qualify M0 for downstream work: the capability blockers in the [compatibility evidence](../../../docs/compatibility/blood-toolchain.md) require separate decisions. M0 is not a production readiness claim.
