# Synthetic UTC observation

Check whether an isolated Chrony observer can obtain two recent, authenticated NTS observations without adjusting any clock.

```sh
sh examples/support-triage/time-authority/observe-nts.sh
```

The witness runs on Linux arm64 or amd64 in Podman or Docker (`CONTAINER_ENGINE=docker`). It pins the base image, Chrony, and CA package. It needs network access to fetch packages and reach the public [Cloudflare](https://developers.cloudflare.com/time-services/nts/) and [Netnod](https://www.netnod.se/netnod-time/how-to-use-nts) NTS services. It neither publishes a listener nor mounts a host directory. Chrony runs with `-x` and the container has no `SYS_TIME` capability.

The command waits for a clock correction of at most 0.5 seconds and reported skew of at most 250 ppm. It then requires a recent response and NTS cookies from both configured sources. If anything is unavailable, commands fail rather than supplying fallback time.

A passing observation does not establish a bound at request serialization. [The Redis profile](../../../research/b06b-redis-profile-proposal.md) still needs a separately trusted uncertainty interval through each admission deadline, a durable fence, and a real clock-fault replay. The [webhook profile](../../../research/webhook-verifier-profile.md) still needs independent health at verification. NTS authenticates observations; it does not make the two services infallible or qualify production clocks.
