# Protected local export quota

This C05 example combines C04's current tenant grants with C03's completed-body capacity admission and a single-replica weekly usage meter. It is a synthetic private-listener fixture, not a production authentication gateway: the `X-BloodAPI-Subject` assertion is trusted only on its isolated Unix socket. Never expose that socket to untrusted clients. A production deployment needs a qualified authentication gateway and private transport.

The server assigns Free 100 and Pro 10,000 export calls per UTC calendar week. A server-owned exact tenant, issuer, principal and operation override takes precedence. The fixture gives Alice in `acme` a two-call override solely to make the limit observable; Bob in `beta` uses Pro. Caller headers cannot select a plan or an override. Unknown entitlement or unavailable authority/meter fails closed with 503. Current authorization and entitlement are checked again when the call is debited; the short lock order is ticket authority, entitlement, then meter, and no lock is held across capacity reservation or export execution. Plan changes preserve the existing weekly count. Monday 00:00 UTC starts a new week; a backwards clock fails closed. Duplicate entitlement or override keys are rejected.

The self-usage route requires its own `usage.self` permission, accepts only `route=exports`, and always identifies the caller from the trusted assertion. It has no peer selector and does not debit the meter. The export requires `exports.create`. Both fixture grants are synthetic tenant-scoped `exporter` grants.

## Run locally

Install the [pinned Blood compiler](../releases/preview.md#inspect-a-candidate-without-changing-it). From the repository root:

```sh
BLOOD=blood sh examples/support-triage/quota/run.sh issuer
```

The runner prints `UNIX /private/tmp/.../app.sock`; in another terminal set `SOCKET` to that printed path. The runner creates and removes a temporary workspace and the listener creates a private socket directory. Stop it with Ctrl-C.

```sh
SOCKET=/private/tmp/REPLACE_WITH_PRINTED_DIRECTORY/app.sock
curl -i --unix-socket "$SOCKET" -H 'X-BloodAPI-Subject: alice' \
  -H 'Content-Type: application/json' -d '{"source":"batch-1"}' \
  http://localhost/tenants/acme/exports
curl -i --unix-socket "$SOCKET" -H 'X-BloodAPI-Subject: alice' \
  'http://localhost/tenants/acme/usage/self?route=exports'
```

The first export returns `200 {"exported":1}`; usage reports limit 2, used 1, remaining 1, and the next Monday as `resets_at`. After one more successful export, a third returns correlated `429 application/problem+json` with type `urn:bloodapi:problem:quota-exhausted` and integer `Retry-After` seconds. Bob remains eligible on `/tenants/beta/exports`; Bob cannot read Alice's tenant usage. The synthetic source `fail` returns 500 after admission and still consumes a call. Malformed input, denied authority, exhausted quota and capacity rejection do not consume one.

To observe capacity refusal, start a fresh listener with `BLOOD=blood sh examples/support-triage/quota/run.sh issuer overloaded` and repeat the export against its printed socket. This startup mode sets execution capacity to zero. The listener returns a correlated `503` without `Retry-After`. The request cannot set capacity.

To replay both listeners, including the usage and denial checks, run:

```sh
BLOOD=blood sh examples/support-triage/quota/replay.sh
```

The meter is bounded and in memory. Restart loses counts, and multiple replicas have independent allowances; this is neither a durable quota nor a billing ledger. A shared atomic meter is a separate B06b qualification.

An optional nginx abuse limit is separate from the application allowance. Include `examples/support-triage/quota/edge-zone.conf` once in nginx's `http` context and `edge-location.conf` inside the existing authenticated export location; omit both to disable it. Operators can change the zone rate and burst independently. The example keys by the directly connected peer rather than a spoofable forwarding header; behind a proxy, configure and qualify nginx's trusted real-IP boundary separately before using a client-IP key. Apply the location snippet only to business traffic, not health probes. nginx may count malformed or unauthorized requests and may emit its own 429 before the application runs; this does not debit the weekly quota or provide the application's quota Problem Details. The private Unix-socket fixture itself does not launch nginx.
