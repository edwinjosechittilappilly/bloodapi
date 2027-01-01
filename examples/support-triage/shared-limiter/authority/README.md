# Redis quota transition witness

Run the shared quota transition against a pinned Redis OSS 8.4.10 image. This internal witness tests one Redis record per tenant. It is not a BloodAPI deployment example or a supported limiter.

```sh
bash examples/support-triage/shared-limiter/authority/replay.sh
```

Run from the repository root with Podman and `jq`. The script starts one network-isolated container and removes it when done. It checks that a debit advances the tenant and principal/route meters together, a policy update keeps existing usage, and rejected requests leave the record unchanged. A definite quota refusal reports the number of seconds until reset from the same Redis `TIME` read that decided it. The replay also checks contention across eight Redis clients and verifies that a memory-limit refusal leaves the record unchanged.

## Check Redis process recovery

```sh
node examples/support-triage/shared-limiter/recovery/redis-aof-witness.cjs
```

Use Node 26.13.1 and Podman, or set `CONTAINER_ENGINE=docker`. This separate witness enables AOF with `appendfsync always`. It saves expected counts and exact AOF history outside Redis before `SIGKILL`, restarts the same primary, and compares both. A valid but older history, changed history with identical visible counts, incomplete history, or an unresolved journal entry must fail that comparison.

## Separate quota and cache stores

```sh
bash examples/support-triage/shared-limiter/isolation/replay.sh
```

This replay starts two independent Redis processes without network listeners and uses distinct credentials and ACLs. Only the private authority account runs the quota transition. The replay refuses cross-store credentials, flushes and evicts entries on the cache, and verifies that quota usage does not change. Cache reads and writes still work while the quota store is stopped.

The [synthetic profile](../../../../research/b06b-redis-profile-proposal.md) also requires actual BloodAPI replicas, independently trusted time, authenticated policy changes, and a durable admission fence. These witnesses do not deploy those controls or prove power-loss durability.
