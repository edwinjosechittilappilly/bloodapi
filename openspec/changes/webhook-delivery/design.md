# Design

## Context

SPEC B04 and `research/feature-exploration.md` separate raw-byte provider verification from delivery and require durable storage. Existing support examples are planned, not evidence of an implementation. B04a is independent of runs; B04b waits for B02b.

## Goals / Non-Goals

**Goals:** Durable verified intake and bounded, observable at-least-once delivery with explicit tenant boundaries.

**Non-Goals:** Signature primitives, generic event broker, exactly-once effects, ordered delivery, or production readiness claims from fixture tests.

## Decisions

Use a reviewed provider-specific verifier/SDK for exact bytes and provider timestamps; select and pin the provider, supported schema, secret rotation and time window in the webhook trust decision before B04a. Validate size, media type, signature, timestamp and typed event before a transaction atomically persists scoped dedupe and inbox work. Dedupe key includes provider, authenticated endpoint/tenant and event ID; conflicting payload under an existing key is rejected and alerted, not silently accepted. Commit failure is non-2xx. A concurrent duplicate returns 2xx only after the original durable transaction is known committed.

For B04b atomically insert the outbox row alongside the B02 completion transition in the same transactional store. A delivery ID remains stable for retry and replay. The chosen established signer/library and version, attempt schedule, timeout, maximum attempts, retention and authorized replay window must be reviewed and documented before implementation; no custom signature scheme. Resolve and connect through a vetted HTTPS egress component with destination allowlist and actual connected address enforcement; disable redirects or validate each redirect and connection, including DNS changes and replay attempts. Non-retryable responses and exhausted attempts become observable terminal failures. Receiver transactionally deduplicates ID with its side effect; no consumer exactly-once promise.

Example contract (illustrative fixture headers depend on selected provider): `POST /webhooks/provider` with a verified `{"id":"evt-1","type":"ticket.updated","data":{"ticket_id":"t-17"}}` returns `202` only after commit; an invalid signature returns `400` and stores nothing; unavailable storage returns `503`. An outbound `triage.completed` with event ID `evt-2` and delivery ID `del-1` receives `503`, then `204` after retry; the receiver applies it once. An authorized replay within the retention window sends the same event and delivery identity to the same consumer, while each transport attempt has a distinct attempt identifier and an observable replay/attempt status and outcome. Consumer deduplication is scoped by tenant, consumer and stable event/delivery identity and committed with its effect; the replay cannot bypass egress or produce a second effect. Unauthorized or expired replay is refused without an attempt. Retention for the dedupe record covers the entire authorized replay window.

## Risks / Trade-offs

A committed but unacknowledged intake can be retried, hence dedupe retention must cover the provider window. DNS policy must bind validation to the actual connection. Persisted sensitive content requires deletion, restore and redacted logs; a fixture is not a production qualification.
