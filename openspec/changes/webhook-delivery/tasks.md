# Tasks

Planning `bloodapi-97n.38`; feature `bloodapi-97n.17`. After approval create child Beads per task and separate B04a/B04b PRs; do not claim either as complete until reviewed and merged.

## 1. B04a inbound after M1 and trust/storage decisions

- [ ] 1.1 Record approved provider verifier/SDK pin, schemas, timestamp and key rotation, dedupe scope and retention, transactional storage, migration, deletion and recovery policy; do not implement before these decisions.
- [ ] 1.2 Implement bounded raw-byte verification, typed validation and atomic dedupe plus durable inbox; reject mismatched duplicate and storage failure without 2xx.
- [ ] 1.3 Add runnable `examples/support-triage/` fixture for valid, invalid-signature and duplicate requests with exact expected responses; create `docs/batteries/webhook-ingestion.md` with setup, retry and retention.
- [ ] 1.4 Independently verify real listener with concurrent duplicate, invalid bytes, crash before/after commit and storage failure; inspect persistent inbox and effects, record exact head and results.

## 2. B04b outbound after B02b and delivery decision

- [ ] 2.1 Record signer/SDK pin, event schema, atomic outbox boundary, destination/redirect policy, retries, timeouts, retention and replay authorization/window.
- [ ] 2.2 Implement atomic completion/outbox, vetted signing and actual-destination policy on each bounded retry and authorized replay; expose distinct attempt IDs, replay attempt status/outcome and terminal status, retaining stable event, delivery and consumer identity.
- [ ] 2.3 Add runnable `triage.completed` receiver fixture showing 5xx then successful retry and authorized replay to the same consumer, with atomic same-event dedupe and one effect; document sample requests, failure responses, status inspection, delivery limits and operator replay in `docs/batteries/webhook-delivery.md`.
- [ ] 2.4 Independently exercise restart around commit/send, duplicate, permanent receiver failure, successful authorized end-to-end replay, and denied destination/redirect/replay. Queue a replay just before the scheduling cutoff and deliver it afterward to verify retention or expiry refusal. Prove one consumer effect, record attempt outcomes and stable identities, and link the example and guide in the shared indexes.
