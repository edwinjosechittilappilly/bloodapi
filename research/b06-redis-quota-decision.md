# B06b Redis quota: bounded feasibility, not support

**Decision:** retain Redis `EVAL` as a candidate for the optional B06 shared limiter, but do not enable or advertise it. The pinned [Blood 0.0.25 Redis client](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/redis/README.md) supplies `Client.eval` and synchronous per-connection clients. Redis [serializes script execution](https://redis.io/docs/latest/develop/programmability/eval-intro/), making a conditional check and debit feasible on one server. This experiment is not an implementation of C05 admission or B06b.

## Recorded experiment

On 2026-12-29, the [standalone fixture](redis-qualification/run.sh) built Blood 0.0.25 with the official `pkg/redis` at commit `427981f4d5a53da52eaa1f70b75170bd23c2de46` (locked package hash in the fixture), against two isolated, loopback-published Redis 8.4.10 containers. Both Blood processes submitted 200 `EVAL`s for the same tenant and principal with a cap of 100. The result was 50 admissions from each, 100 total, and both stored counters were 100. The fixture then used the same Lua script through the image's `redis-cli`: Bob reached a cap of 2, a denial left the tenant counter at 2, Carol received a separate allowance, Bob's increase to 4 admitted against his existing 2, and a decrease to 1 denied with his usage still 3. The other tenant had already exhausted its own quota. Flushing the *separate Redis server* used as a cache left Bob's count and denial unchanged. Both counter keys reported the expected absolute expiration. The quota server was configured `noeviction` and its configuration was read back.

Outage evidence is narrower: after stopping the quota container, **two new** Blood client connection attempts failed with no admission output. No HTTP handler, HTTP `503`, in-flight timeout, ambiguous write, ACL enforcement, failover, or recovery was exercised. The two processes are independent clients, not BloodAPI replicas. Cache separation here is two servers without credentials, not proof of production access isolation.

## Reproduce

Requires a working Podman service (or Docker via `CONTAINER_ENGINE=docker`), host loopback port publication, POSIX shell and tools, Blood **0.0.25** with its compiler toolchain, and access to the official pinned Blood package dependencies for `blood build --frozen`. The fixture requires the following immutable ARM64 image, whose digest was published by the [Docker Official Images Redis metadata](https://github.com/docker-library/repo-info/blob/master/repos/redis/remote/8.4.md); substitute neither an unpinned tag nor a production server:

```sh
podman pull docker.io/library/redis@sha256:bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9
cd research/redis-qualification
/path/to/blood pkg fetch
BLOOD=/path/to/blood sh run.sh
```

Inputs are the fixture's fixed limits (100 for contention; 2, 4 and 1 for Bob), two fixed tenant/principal pairs, and the current UTC week. The expiry is next Monday plus one hour; the image is test-only with persistence disabled. Example output from the recorded run:

```text
Redis 8.4.10; two Blood clients admitted 50 + 50 = 100; isolated principals, tier changes, TTL and cache flush passed
Both Blood clients failed to connect during stopped-server outage; no admission output.
```

The split need not be equal; the fixture requires both clients to admit at least one request and exactly 100 in total. A missing image, non-0.0.25 compiler, dependency/build failure, unavailable container service, failed assertion, or unexpected successful outage connection exits nonzero. Unique container names, ephemeral loopback ports and a temporary workspace are removed by the fixture; it never targets existing Redis instances.

## Required before integration

* C05's calendar week is Monday 00:00 UTC to the next Monday. The future adapter must derive the stable window and next boundary with a trusted clock, reject unsafe rollback or stale-window requests, and expire no earlier than reset. The fixture computes a current window and gives counters a one-hour retention margin; it does not test a boundary race or clock skew. Keys in the fixture are illustrative fixed strings, not collision-free production encodings. Production keys need stable meter, tenant, issuer, authenticated principal, operation and UTC window as applicable; exclude tier and ceiling, resolving server-owned current tier and overrides before deciding.
* Redis isolation is not transaction rollback. The fixture's two `SET`s are serialized against other commands, and tested denials write neither key; it does **not** establish all-or-none behavior after an error between writes. Before implementation, prove error-safe multi-meter state transitions, validate all inputs and failure modes, and test same-slot placement or reject Redis Cluster. Do not use this demonstration script as production code. The [`EVAL` documentation](https://redis.io/docs/latest/commands/eval/) notes clustered behavior varies.
* Require isolated quota credentials, administrative controls and a separate datastore from cache lifecycle operations. [`noeviction`](https://redis.io/docs/latest/develop/reference/eviction/) avoids memory-policy eviction but makes writes fail under memory pressure; it cannot prevent deletion, restart loss, expiry mistakes or restore loss. Qualify capacity and monitoring and fail closed when state correctness is uncertain.
* A timeout after sending a debit is ambiguous: the server may have applied it. Never start protected work or retry as if no debit occurred without an explicitly designed reconciliation mechanism. Map definite exhaustion to `429` with known reset; unavailable, uncertain or untrusted quota state to `503`, with no local fallback or handler execution. Those mappings require actual integrated tests.
* This single test server has no persistence and must not be deployed. [Redis persistence](https://redis.io/docs/latest/operate/oss_and_stack/management/persistence/) has configuration-dependent loss windows; [replication](https://redis.io/docs/latest/operate/oss_and_stack/management/replication/) is asynchronous by default, and even `WAIT` does not make failover strongly consistent. Qualify a specific topology, persistence, failover, restore and counter-loss detection before claiming a strict aggregate limit; otherwise reject the topology or remain closed. Blood itself warns that its TLS is early and unaudited.
