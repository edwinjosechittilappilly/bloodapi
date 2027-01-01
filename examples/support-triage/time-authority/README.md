# Synthetic UTC observation

Check whether an isolated Chrony observer can obtain two recent, authenticated NTS observations without adjusting any clock.

```sh
observer=examples/support-triage/time-authority/observe-nts.sh
podman pull "$(sh "$observer" --image)"
sh "$observer"
```

Run with Podman on Linux arm64 or amd64, or with a Podman Linux VM. Pull the pinned image as a separate setup step. The observer uses only the cached image, and Podman stops and removes its container if it runs longer than 150 seconds, including package installation. It needs network access to fetch the pinned packages and reach the public [Cloudflare](https://developers.cloudflare.com/time-services/nts/) and [Netnod](https://www.netnod.se/netnod-time/how-to-use-nts) NTS services. It neither publishes a listener nor mounts a host directory. Chrony runs with `-x` and the container has no `SYS_TIME` capability.

The printed tracking report must show normal leap status, clock correction at most 0.5 seconds, and reported skew at most 250 ppm. One configured source must be selected and the other selectable; both must have a recent response and usable NTS cookies. If those checks fail, the command exits without supplying fallback time.

A passing observation does not establish a bound at request serialization. [The Redis profile](../../../research/b06b-redis-profile-proposal.md) still needs a separately trusted uncertainty interval through each admission deadline, a durable fence, and a real clock-fault replay. The [webhook profile](../../../research/webhook-verifier-profile.md) still needs independent health at verification. NTS authenticates observations; it does not make the two services infallible or qualify production clocks.
