# Redis quota transition witness

Run the shared quota transition against a pinned Redis OSS 8.4.10 image. This internal witness tests one Redis record per tenant. It is not a BloodAPI deployment example or a supported limiter.

```sh
bash examples/support-triage/shared-limiter/authority/replay.sh
```

Run from the repository root with Podman and `jq`. The script starts one network-isolated container and removes it when done. It checks that a debit advances the tenant and principal/route meters together, a policy update keeps existing usage, and rejected requests leave the record unchanged. It also compares counts after eight concurrent Redis clients and verifies that a memory-limit refusal leaves the record unchanged.

The [synthetic profile](../../../../research/b06b-redis-profile-proposal.md) also requires actual BloodAPI replicas, independently trusted time, authenticated policy changes, and continuity across Redis failures. This witness disables persistence and does not qualify those guarantees.
