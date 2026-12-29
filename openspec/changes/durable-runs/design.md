# Design

## Context

SPEC B02 and delivery-plan B02a/B02b require an optional persistent run battery; existing support-triage scenarios are planning examples, not executable proof. The repository currently has HTTP, lifecycle and contract seams but no established durable store. Storage and approval authority remain explicit upstream decisions.

## Goals / Non-Goals

**Goals:** A provider-free asynchronous routing decision; atomic admission and recovery despite process loss; scoped event replay with a gap-free recovery boundary.

**Non-Goals:** Agent autonomy, model providers, outbound execution, distributed workflow DSL, ephemeral SSE cancellation changes, and approval execution (B03).

## Decisions

- Select one persistent backend through the storage decision before implementation. It must offer transactional unique keys, conditional/fenced writes and consistent snapshot/watermark reads. A memory queue or separate uncoordinated enqueue cannot satisfy acceptance. Qualify migration, deletion, backups and restore on the selected backend before claiming support.
- Within a single transaction authorize admission, reserve tenant/system outstanding capacity (including later approval waits), insert run, normalized input identity, scoped idempotency record, initial checkpoint and runnable work. Use a uniqueness constraint and resolve simultaneous retries after reauthorization. Retain the key for a documented window independent of event retention; afterward it is a new request. Backend unavailability fails closed without 202.
- Lease claims increment a monotonic fence; every checkpoint, event, completion and execution claim is conditional on current fence. Expired or superseded owners cannot commit. A restarted worker recovers committed work; retry only steps safe to repeat. Immediately before every deferred ticket repository read, including execution after resume, resolve the original requester's current grant and tenant and routing-resource scope; revoked permissions or unavailable authorization fail closed without reading. Admission-time permission and saved input are not authority for a later read. Cancellation and action-claim ordering share a durable transaction: cancellation recorded first prevents a claim, while a claimed effect may finish. A terminal run cannot erase an outcome.
- Events are ordered per run and bounded by count/time. Opaque cursor binds run, tenant and position, and is never authority. Reauthorize every read and reconnect; malformed, foreign and expired cursors are handled without revealing another resource. For expiry return an authorized snapshot plus watermark read from the same transaction/snapshot, then replay strictly after the watermark; an event committed during recovery is neither lost nor duplicated. If retention advances past that watermark before or during replay, do not silently skip the gap: issue an explicit reset (ordinary response before headers or typed reset event once streaming), discard the obsolete recovery position and require a fresh authorized snapshot/watermark.
- Disconnect releases only the event subscription; explicit cancel is separate. Unlike C06 ephemeral work, durable work continues independently. Protect all run, result, event and cancellation operations with current resource permissions. Avoid payloads and identities in default logs.
- A vetted outbound runner or delegation is a separate opt-in profile requiring independent egress/authentication and effect qualification; do not substitute it for local app runs or add a model dependency. Reject an unavailable selected backend instead of fabricating success.

## Risks / Trade-offs

Long waits count against capacity and retention is bounded; operators must set and document limits and retention. Snapshot isolation and fencing need real backend concurrency/crash tests; no exactly-once or production support follows from a fake. Restores must reconcile ambiguous external effects before dispatch resumes, and repeatedly trapping jobs need quarantine for production qualification.
