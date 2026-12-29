# B04 support-ticket webhook trust and delivery candidate

**Status: proposed research decision, not implemented, tested, approved or production-supported.** Bead `bloodapi-97n.17.1`; [SPEC B04](../SPEC.md) and the [webhook-delivery plan in PR #36](https://github.com/edwinjosechittilappilly/bloodapi/pull/36) govern. PR #36 is planning, not evidence of delivery. B04a is standalone after M1 and the trust/storage decisions; B04b additionally needs the B02 durable completion transaction. This profile describes a **fictional support-ticket provider contract**, not Zendesk, Stripe, or a claim that a named external provider emits this wire format. Adoption by a real provider requires its independently documented compatible contract and qualification. Stripe's [raw-body verification guidance](https://docs.stripe.com/webhooks/signature?lang=node) is industry motivation, not this protocol.

## Choice and trust boundary

Use the maintained [Standard Webhooks JavaScript library `standardwebhooks` 1.4.2](https://www.npmjs.com/package/standardwebhooks/v/1.4.2), a candidate exact pin for a separately deployed Node verifier/signer gateway. Its [published package metadata](https://registry.npmjs.org/standardwebhooks/1.4.2), lockfile integrity, Node runtime and gateway image digest must be pinned and reviewed before qualification. The [versioned source](https://github.com/standard-webhooks/standard-webhooks/blob/d897a9ffdcbb694d8b7fcfbbe18aba43fe0dbddf/libraries/javascript/src/index.ts) and [library usage](https://github.com/standard-webhooks/standard-webhooks/tree/d897a9ffdcbb694d8b7fcfbbe18aba43fe0dbddf/libraries/javascript) document raw byte verification and signing. The SDK uses established bundled dependencies; Blood's unaudited native crypto is not a security boundary. No custom signing or verification implementation. Upgrade only with dependency review and complete interoperability and negative replay evidence.

The candidate uses the library's symmetric `Webhook` API (`v1`) for a controlled provider and controlled receiver; each endpoint has a different randomly provisioned `whsec_` secret, separate for inbound/outbound and environment. Both parties holding a shared signing secret can sign, so this profile is **not** suitable where the receiver must be unable to impersonate the sender. A third-party tenant requires an independently reviewed asymmetric or provider-specific profile, not a silent extension of this one. Standard Webhooks specifies [headers and rotation](https://github.com/standard-webhooks/standard-webhooks/blob/main/spec/standard-webhooks.md#webhook-headers-sending-metadata-to-consumers).

Public TLS terminates at the vetted ingress. Only the gateway may reach Blood's dedicated private listener, through an access-controlled local socket or mutually authenticated isolated link; disallow public/direct bypass. Strip all client-supplied internal identity/assertion headers at ingress. The gateway selects its provisioned provider endpoint and tenant from the route/configuration, never from an unverified header or JSON; it passes the verified, typed event and that trusted binding over the private boundary. No tenant identity asserted in the body is authority. Verify permissions and ticket-to-tenant mapping before processing. Gateway failure, missing key/configuration, unavailable private link or storage fail closed. Keep bodies, signatures, secrets and sensitive ticket fields out of default logs; record bounded IDs and status under access control.

## Inbound: ticket update

Configure an explicit provider account, endpoint ID, tenant binding, current secret and at most one previous secret, and the endpoint's supported schema/version. Provision secrets out of band from a secret manager; never accept a key from a request. Rotate by provisioning the new key to verifier and sender, sign with both during an explicitly scheduled overlap, try verification with each configured key, then remove the old key at the deadline. An emergency revocation removes a compromised key immediately, accepting possible delivery failure. Separate endpoint secrets prevent cross-tenant verification. Readiness fails for missing, invalid or expired mandatory configuration; do not fall back to another endpoint's key.

At ingress enforce HTTPS, POST, `application/json` with UTF-8, no `Content-Encoding`, a 32 KiB maximum body and bounded headers/read deadlines. Reject duplicate instances of each security header; normalize header names only. Require exactly one `webhook-id`, `webhook-timestamp` and `webhook-signature` header; the signature value may contain multiple space-separated `v1` signatures for rotation. IDs are 1–128 ASCII letters, digits, `_` or `-`; the timestamp is canonical decimal Unix seconds. The signature authenticates those two header values and the exact body; content type, path, any transport attempt ID, and arbitrary headers are not authenticated by this protocol. Restrict path/config independently. Keep the original body bytes unchanged; call `new Webhook(secret).verify(rawBytes, headers, { jsonParse: false })` before UTF-8 decoding, JSON parsing, normalization or business processing. After successful verification, strictly decode UTF-8, parse once and validate the typed versioned schema. Verify with only the configured active keys. Never verify a reserialized body.

The library enforces a fixed ±300-second attempt timestamp tolerance using its system clock; require synchronized UTC clocks and alert on clock-health failure. Independently require canonical timestamp syntax before invoking it, and check the signed `occurred_at` is no more than 300 seconds in the future and no older than 7 days at admission. A provider retry gets a fresh signed attempt timestamp but preserves `webhook-id`, payload and event identity. This bounded event age is this fictional provider's explicit contract, not a general Standard Webhooks guarantee. A new event after the cutoff needs a new event ID, not resurrection of the old event.

The provider's signed `webhook-id` is its stable **delivery/message ID**, not a per-attempt identifier; body `id` is its stable **natural event ID**. They are distinct namespaces and neither is globally unique. Require a provider to retain one unchanged body and message ID for retries of an event for this endpoint. Deduplicate atomically on `(provider account, configured endpoint, tenant, natural event ID)`; also reserve `(provider account, configured endpoint, tenant, webhook-id)` and link it to that event. Same event ID with different immutable body bytes or message ID, or same message ID with a different event/body, returns `409` and alerts, with no work. Use an exact stored immutable payload comparison or a vetted storage identity mechanism; do not invent a cryptographic primitive. Commit both identity records and one durable inbox work item, or the resulting ticket change, in one database transaction. Concurrent duplicates wait for the committed winner; a rollback leaves no reservation; `202` is sent only after commit, including duplicate acknowledgement. A worker processing an inbox must transactionally couple its own dedupe and ticket change, or use a documented idempotent downstream write; an inbox alone does not guarantee one effect.

Retain inbound identity records until at least `occurred_at + 8 days`, including the clock allowance, and never remove unprocessed work; reject admission once the 7-day event age expires even if a fresh signature is presented. Backups/restores must retain or reconcile identity records and effects together before processing resumes. Payload retention/deletion and migrations depend on the selected transactional backend; this profile does not select or qualify one. No in-memory queue or uncoordinated cache satisfies the commit rule.

### Planned sample inbound contract — illustrative only

A synthetic provider sends the following exact JSON bytes (one line, no final newline). The placeholder is not a valid signature; generate an actual signature only with the chosen SDK and fixture key. `webhook-timestamp` and `occurred_at` must be current under the policy above.

```http
POST /webhooks/support-provider HTTP/1.1
Content-Type: application/json
webhook-id: msg_17
webhook-timestamp: 1798545600
webhook-signature: v1,<generated-by-sdk>

{"id":"evt_17","type":"ticket.updated","schema_version":1,"occurred_at":"2026-12-29T12:00:00Z","data":{"ticket_id":"t_17","revision":7}}
```

`id`, `type`, `schema_version`, `occurred_at`, `data.ticket_id` and positive integer `data.revision` are required; the supported event is `ticket.updated` version 1. IDs have the same bounded alphabet above. Unknown versions/types are rejected; only the configured tenant's existing ticket may be affected. Accepted after durable commit, including an identical duplicate:

```http
HTTP/1.1 202 Accepted
Content-Type: application/json
Cache-Control: no-store

{"event_id":"evt_17","status":"accepted"}
```

Response policy: malformed/missing or invalid signature, stale/future timestamp and expired event `400`; unsupported media/encoding `415`; oversized body `413`; authenticated but schema-invalid event `422`; conflicting immutable identities `409`; unavailable gateway, configuration, storage or commit outcome not known `503`. A denied tenant/ticket is a uniform `404`; no ticket existence is disclosed. No rejected request queues work. Use redacted RFC 9457 Problem Details with stable problem types and a correlation ID, never verifier errors or keys. If a commit succeeded but the acknowledgement was lost, a retry resolves through committed dedupe.

## Outbound: completed triage

On B02 completion, the same transaction commits terminal run state, a `triage.completed` event and an outbox row per configured consumer. The producer assigns a natural event ID once; each consumer receives a different stable delivery/message ID, used as `webhook-id`. A new opaque attempt ID is generated and persisted per network attempt and is **observability only**, never the dedupe key. Each retry/replay reuses the event ID, delivery ID, immutable body and consumer; it receives a fresh attempt timestamp and a signature using `Webhook.sign(deliveryId, new Date(timestamp), rawBody)`. The receiver verifies the same signed headers and bytes before parsing, binds the secret to the configured tenant/consumer, and atomically commits `(tenant, consumer, delivery ID)` and the state change. Also enforce stable natural event identity per consumer so a new delivery ID cannot duplicate the same event. Acknowledgement follows commit. No global ordering or exactly-once transport is promised.

A signed body carries immutable `occurred_at` and `expires_at`, with `expires_at = occurred_at + 7 days`. Receiver clocks are synchronized; reject an event before any effect if `occurred_at` is over 300 seconds in the future or local UTC is at/after `expires_at`. Keep consumer identity records until at least `expires_at + 10 minutes`, accounting for the allowed clock skew; never apply an expired event even after its dedupe row is deleted. The producer schedules operator replay only before `expires_at - 10 minutes`, with an explicit maximum one-minute queue residence and five-second attempt deadline; recheck expiration at dispatch, reject rather than send if the deadline cannot fit. Receiver expiration still governs if an attempt crosses the cutoff. Retain event, outbox, attempts and replay authorization/audit data for at least 8 days from occurrence and longer while unresolved; apply documented privacy/deletion policy. These fixed limits are candidate operational choices, not library defaults.

For each initial dispatch or authorized replay, make at most five attempts: immediately, then after 10 seconds, 1 minute, 5 minutes and 30 minutes, each with bounded jitter of 0–10% added, subject to expiry; connect timeout 2 seconds and total attempt deadline 5 seconds. Treat any 2xx as acknowledged; network failure, timeout, `408`, `429` and `5xx` are retryable, respecting a valid `Retry-After` only when it fits the remaining budget and expiry. Other `4xx`, `3xx`, policy denial and exhaustion are terminal undelivered. Stop retries at the earliest deadline. A timeout is ambiguous and may have committed at the receiver, hence dedupe is mandatory. Authorized tenant-scoped operator replay can start one new bounded sequence before the cutoff, against the original consumer and unchanged event/delivery; persist who authorized it and each attempt's queued/running/succeeded/failed/denied outcome. Do not silently retarget a replay or retry after expiry.

Only an administrator may configure an exact HTTPS hostname, port 443 and path for each tenant/consumer; no userinfo, IP literals, arbitrary ports or dynamic payload-derived URLs. Use a separately vetted HTTPS egress gateway that checks the allowlist, resolves at each attempt, rejects non-public/special-use addresses, connects only to a checked address, verifies TLS hostname/certificate and records the actual peer. Disable redirects; any `3xx` is terminal and never followed. Apply the same checks to every retry and replay, including DNS changes. Egress network controls provide defense in depth. If the gateway cannot bind its resolution policy to the actual connection, fail closed and do not claim the profile. See [OWASP SSRF prevention](https://cheatsheetseries.owasp.org/cheatsheets/Server_Side_Request_Forgery_Prevention_Cheat_Sheet.html).

### Planned sample outbound contract — illustrative only

```http
POST /hooks/triage HTTP/1.1
Content-Type: application/json
webhook-id: del_17
webhook-timestamp: 1798545600
webhook-signature: v1,<generated-by-sdk>

{"id":"evt_done_17","type":"triage.completed","schema_version":1,"occurred_at":"2026-12-29T12:00:00Z","expires_at":"2027-01-05T12:00:00Z","data":{"run_id":"run_17","ticket_id":"t_17","outcome":"review_required"}}
```

For the fixture the receiver first returns `503 Service Unavailable`, then on a fresh signed retry returns `204 No Content` after its transaction; a later authorized replay also returns `204` without a second state change. Each network attempt has a different internal attempt ID, while `evt_done_17` and `del_17` remain unchanged. An inaccessible receiver exhausts the bounded budget and is shown as undelivered. These are intended results, not observed wire evidence.

## Qualification and negative controls

Before implementation acceptance, replay through the actual pinned gateway, real listener and selected transactional store, with synthetic tickets and independently generated SDK signatures. Record exact versions, configuration and results; passing a verifier fixture alone does not qualify the profile.

- Valid exact bytes and both keys during rotation pass; removed/other-tenant keys fail. Missing, duplicate or malformed headers, modified body or ID, invalid signature, invalid UTF-8 and malformed JSON do not write. Oversize, content encoding, schema and type mismatches get their specified errors.
- Exercise old/future attempt timestamps, unhealthy clock, old/future event occurrence and cutoff boundaries; a newly signed expired event must not revive deleted dedupe. Confirm event and attempt timestamps are not confused.
- Sequential and concurrent duplicates commit one inbox item/effect; conflicting event or message IDs fail without mutation. Crash before commit and after commit before acknowledgement, unavailable storage, worker restart and restoration must not lose accepted work or produce a second effect.
- Deliver a 5xx then 204, a timeout after receiver commit, an always-failing receiver, and authorized replay of an already accepted event; inspect stable event/delivery IDs, distinct attempt IDs, outcomes and exactly one receiver write. Queue immediately before replay cutoff, dispatch after cutoff/expiry and verify the documented refusal or dedupe, never a second effect.
- Verify denied tenant/consumer, unauthorized replay, direct Blood access, spoofed internal headers, verifier outage, unapproved hostname, private or changed DNS answer, mismatched TLS certificate and redirects never reach an unauthorized destination. Cover retry and replay, not just the initial attempt.
- Exercise key rotation and emergency revocation, backup/restore, retention deletion and privacy controls. Confirm transaction store and egress gateway selection, actual-peer enforcement and runtime/platform pins before any supported or production claim.
