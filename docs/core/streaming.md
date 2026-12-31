# Stream a support export

An ephemeral export sends progress before the result is ready. This preview uses synthetic tickets and does not call a model. A disconnect cancels the export; this endpoint has no saved progress or replay cursor.

## Run the replay

Set up the [authenticated ingress example](../../examples/support-triage/auth-edge/README.md#run-the-replay), including its pinned Blood version and Ubuntu prerequisites. From the repository root:

```sh
BLOOD=blood BLOODAPI_PROTECTED_CORE=1 BLOODAPI_PROTECTED_STREAMS=1 \
  sh examples/support-triage/auth-edge/protected-replay.sh
```

The replay creates disposable issuer credentials. nginx verifies the caller, then forwards the request over the private Unix socket. The listener checks the current tenant grant and ticket before starting work. You do not supply a model, external API credential, or ticket data.

## Read progress, then the result

The replay sends `GET /tenants/acme/exports/42/events` with its synthetic bearer token. The first progress frame arrives while the replay is still holding completion:

```text
event: progress
data: {"completed":16,"total":17}

```

A blank line finishes the frame. `completed` and `total` count bytes checked in the synthetic title, not a result. The server can also send `: keepalive` while it waits. When the title has passed validation, the stream finishes with:

```text
event: complete
data: {"exported":1,"title_bytes":17}

```

Both the private listener and nginx serve `text/event-stream` with `Cache-Control: no-store`. A caller from another authorized tenant can export its own ticket `42`; it does not get this tenant's result. A request without credentials gets a `401`. An inaccessible ticket and a missing ticket return a concealed `404`. Weekly exhaustion returns `429` and `Retry-After` before any stream begins.

## Handle interruption

After headers, an export failure can send `event: error` with `{"code":"export_failed"}`. A deadline can send `{"code":"deadline_exceeded"}` on an error event while the connection is writable. Treat an error, a partial frame, and EOF without `complete` as incomplete. BloodAPI never retries a stream after progress is visible.

The fixture caps a frame at 512 bytes and keeps one pending producer frame. It checks the producer for five seconds without work progress and 30 seconds total, independently of one-second heartbeats. The native listener also limits socket writes with a one-second **inactivity** timeout. That timeout does not guarantee a fixed delivery time for a terminal frame that is still making progress through the proxy. Admission returns only after the producer stops and the transport closes.

This is a single-replica preview. Streaming and buffered exports debit the same local `exports` meter; see [Local quotas and overload](limits.md). Durable runs and reconnectable events are separate [delivery milestones](../delivery-plan.md).
