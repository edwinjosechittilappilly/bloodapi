# Redis quota witnesses

## Run the two-replica export test

Use Ubuntu 24.04 x86-64, Blood 0.0.30, Docker without UID remapping, and Node 26.13.1. Run as a normal user with access to the Docker daemon:

```sh
bash examples/support-triage/shared-limiter/replay.sh
```

Two BloodAPI processes serve the protected support export route behind a real Ory issuer and nginx. When Alice and Bob submit to different replicas for the last slot in Acme's allowance, one export starts and the other returns `429` with `Retry-After`. Either replica can report the caller's usage. If Redis cannot answer, or if an accepted debit's reply is lost, the route returns `503` before starting work. In the lost-reply case, the debit still counts.

The replay also lowers a synthetic principal's allowance to one after an accepted export, leaving a slot in the tenant's quota. It pauses a second request before Redis sees it, publishes the new policy, then sends the paused request to the old authority revision. The replica records the stale decision against the request ID and returns `503` before the export handler starts. Both replicas report `limit: 1`, `used: 1`, `remaining: 0`, and the same weekly reset. New exports return `429` with `Retry-After`.

Neither replica has the Redis write credential. The authority and the isolated test publisher use it to exercise the transition with a short synthetic time interval. This does not qualify a production publisher, trusted UTC, a durable admission fence, or automatic recovery.

## Check the atomic transition

Run the shared quota transition against a pinned Redis OSS 8.4.10 image. This internal witness tests one Redis record per tenant. It is not a BloodAPI deployment example or a supported limiter.

```sh
bash examples/support-triage/shared-limiter/authority/replay.sh
```

Run from the repository root with Podman and `jq`, or set `CONTAINER_ENGINE=docker`. The script starts one network-isolated container and removes it when done. It checks that a debit advances the tenant and principal/route meters together, a policy update keeps existing usage, and rejected requests leave the record unchanged. A definite quota refusal reports the number of seconds until reset from the same Redis `TIME` read that decided it.

A successful debit can clear a closed week's meters once the entire supplied time interval is at or past Monday 01:00 UTC. The same write records the active week's debit and preserves its earlier usage, the policy, and the non-expiring authority record. Usage reads, policy updates, and refusals don't clear anything.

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

The [synthetic profile](../../../../research/b06b-redis-profile-proposal.md) lists the remaining qualification gates. These witnesses do not prove power-loss durability or qualify a supported deployment.
