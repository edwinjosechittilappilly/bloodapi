# Replay a signed webhook

Send a signed `ticket.updated` event to a local HTTPS endpoint. The replay delivers the same event twice and checks that only one durable inbox item and one local ticket update result. This is a synthetic fixture, not an adapter for a real webhook provider.

## Run it

Install [Blood 0.0.30](../releases/preview.md#inspect-a-candidate-without-changing-it), Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64, plus Git, Node **26.13.1**, npm **11.20.0**, the `sqlite3` CLI, and OpenSSL. From the repository root on Linux or macOS:

```sh
sh examples/support-triage/webhook-inbox/qualification/wire.sh
```

The script builds a native Blood listener and creates a disposable SQLite database and TLS certificate. The client signs with a fixed test secret, sends requests, and checks the database. The script cleans up its temporary files on exit. You don’t need a provider account, API key, or running database service.

## What gets sent

The client posts JSON to `POST /webhooks/support-provider` with `Content-Type: application/json` and the Standard Webhooks headers `Webhook-Id`, `Webhook-Timestamp`, and `Webhook-Signature`. The [fixture client](../../examples/support-triage/webhook-inbox/gateway/wire.test.cjs) fills in a current signed timestamp and sends an event like this:

```json
{
  "id": "evt_17",
  "type": "ticket.updated",
  "schema_version": 1,
  "occurred_at": "2027-01-01T00:00:00Z",
  "data": {"ticket_id": "t_17", "revision": 7}
}
```

The example timestamp above is illustrative; the script generates a fresh event. The gateway verifies the signature over the original body bytes before decoding them. It forwards the verified event to Blood over an owner-only Unix socket. The public listener does not route to that private endpoint.

## Read the result

The first delivery and its concurrent duplicate each get `202 Accepted` after the inbox transaction is known to have committed:

```json
{"event_id":"evt_17","status":"accepted"}
```

The script checks exact stored bytes, one pending item, and one ticket revision change after consumption. A `202` confirms that the inbox accepted the event, not that downstream work finished.

| Send or simulate | Observed response |
| --- | --- |
| Change the body after signing | `400` · `invalid-signature` |
| Re-sign different bytes for the same event and delivery | `409` · `delivery-conflict` |
| Sign an invalid event, such as a fractional `revision` | `422` · `invalid-event` |
| Send more than 32 KiB | `413` · `body-too-large` |
| Report the fixture clock unavailable | `503` · `clock-unavailable` |
| Stop the private listener or force an insert failure | `503` · `service-unavailable` |

## Retry and retention

If a reply is lost, retry with the same `Webhook-Id` and exact event bytes but a fresh signed attempt timestamp. A `503` doesn’t tell you whether a transaction committed. The [crash replay](../../examples/support-triage/webhook-inbox/README.md#check-process-interruption) kills the native writer on either side of commit and proves that the retry creates or acknowledges one item.

The fixture rejects events older than seven days. It keeps dedupe records for at least eight days from event time and never prunes pending work. It also checks sealed cold restore and upgrades a previous schema while admission is closed. See the [fixture readme](../../examples/support-triage/webhook-inbox/README.md#check-retention-and-schema-upgrades) and the [synthetic profile](../../research/webhook-verifier-profile.md) for details.

The clock check in this replay uses a test input. It does not qualify independently verified time at admission, power-loss durability, external consumers, or outbound delivery.
