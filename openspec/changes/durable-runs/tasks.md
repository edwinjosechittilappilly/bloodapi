# Tasks

Parent: `bloodapi-97n.15` (B02); planning `bloodapi-97n.37`. Create/link task beads after plan approval. No implementation until dependencies and the persistent-storage decision are approved.

## 1. B02a durable-runs PR

- [ ] 1.1 Implement typed start/status/result/cancel for the provider-free support routing operation after C03–C05 and C08, backed by the selected persistent backend; atomically commit scoped idempotency, capacity reservation, run, checkpoint and runnable work. Test races, changed input `409`, revoked access, tenant/system outstanding limits including approval waits, backend failure and key expiry.
- [ ] 1.2 Implement fenced worker claims/checkpoints and cancellation ordering; with two real workers pause a stale owner, expire/replace its claim and prove its commits fail; kill/restart worker at acceptance/checkpoint boundaries and prove one resumable run and correct terminal/cancel outcomes. Before each deferred repository read on execution or resume recheck the original requester's current grant and tenant/routing scope; independently prove revoked grant and unavailable authorization cause refusal with zero ticket reads.
- [ ] 1.3 Add runnable `examples/support-triage/` asynchronous no-write routing example and `docs/batteries/runs.md`; include actual request, `202` ID, same-key replay, correlated C02 `409` Problem Details with media type, title and matching request ID header/body, status/result/cancel, limits, retention, deletion, migration and restore instructions and provider-free commands. Independently replay from a clean checkout against the selected real backend; compare output with guide and record backend/version and evidence.

## 2. B02b run-event-recovery PR

- [ ] 2.1 After B02a and C06, implement bounded scoped event log, reauthorization, retained cursor replay and expired-cursor snapshot/watermark from one consistency boundary; test foreign/invalid/revoked cursors, an event committed during recovery, restart, bounds and no omissions/duplicates. Force retention past the returned watermark before replay and during replay; verify explicit reset and a fresh authorized snapshot rather than a silently skipped gap.
- [ ] 2.2 Extend runnable support example and add `docs/batteries/run-events.md` with retained and expired cursor requests, concrete event/snapshot and watermark-rollover reset output and problem response. Independently run over a real listener/proxy: disconnect preserves durable run and reconnect recovers; contrast C06 ephemeral disconnect cancellation. Verify guide output and links from a clean checkout.
- [ ] 2.3 Document supported backend, operational expiry and recovery, deletion and backup/restore; perform migration/restore and stale-worker failure drills before release qualification. Track remaining production trap/quarantine and external-effect reconciliation gates explicitly; no support claim on untested profiles.
