# Cache a protected queue catalog

Use the [queue catalog replay](../../examples/support-triage/application-cache/README.md) to run two BloodAPI replicas against one writable PostgreSQL 17.12 primary. The cache is opt-in and limited to synthetic named queues. BloodAPI Core and ordinary examples do not depend on PostgreSQL.

## Read a queue

The replay obtains a token from its local issuer. The gateway verifies it before BloodAPI checks whether the caller can see this tenant's queue.

```http
GET /tenants/one/queues/triage HTTP/1.1
Authorization: Bearer <fixture-token>
```

`200 OK` with `Cache-Control: no-store`:

```json
{"queue":"triage","version":1,"label":"first"}
```

Both replicas check authorization and the authority's current generation on each read. A warm cache entry saves the payload query, not either check. `GET /tenants/one/queues` reads current authorized membership directly and does not use the cache.

## Change a queue and revoke access

An authorized writer sends `PUT /tenants/one/queues/triage` with `Content-Type: application/json` and `{"label":"second"}`. The reply contains the new version, such as `{"version":2}`. `DELETE` also advances the generation. Recreating the same named queue never reuses an earlier version.

Once the change is acknowledged, new reads on either replica cannot return the previous version. A fill that read it earlier must check the generation again inside the publication transaction. If it lost that race, the fixture reads the authority again or fails closed. A read that already linearized before the change can still finish afterward.

After revocation, the same reader and URL get `404 application/problem+json` with `Cache-Control: no-store`. A caller from another tenant gets the same response as for a missing queue. A supplied `If-None-Match` never changes these protected responses to `304`.

## Limits and recovery

- **Storage:** up to 1,024 entries, 16 MiB of accounted storage, and 64 KiB per entry. Accounting includes key, payload, index key, and metadata; it does not bound PostgreSQL disk usage, WAL, or retained generations. Eviction discards expired entries first, then the oldest publication with a key tie-breaker.
- **Expiry:** up to 60 seconds, never extended by a hit. PostgreSQL wall time and Linux boot-time elapsed checks both apply. The clock guard requires a live heartbeat and the same kernel boot and time namespace. TTL does not replace the write fence.
- **Cache outage:** when only the cache is fenced or cannot accept a value, the app can use a fresh authorized primary read. It never returns an old candidate. Uncertain authentication, primary access, or transaction acknowledgement returns `503`. Reconcile an unknown write against the primary before retrying.
- **Recovery:** keep the profile disabled if topology or clock health is uncertain. On clock uncertainty, clear entries under the budget lock before opening a new epoch. On authority restart or a changed history, verify the single-primary boundary, reconcile acknowledged writes, then establish a new authority identity and epoch. Do not attach a read replica as the authority.

The replay checks the actual pinned PostgreSQL and Blood versions, old fills, session loss, lost commit acknowledgements, current authorization through Chromium, expiry and accounting, and warm payload-read reduction. See the [freshness decision](../../openspec/changes/shared-adapters/catalog-cache-decision.md) for the full boundary. This is a source-preview fixture, not a production cache or deployment guide.
