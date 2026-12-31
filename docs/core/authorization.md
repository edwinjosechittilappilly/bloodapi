# Authorize help desk tickets by tenant

In this example, `agent-demo` can read, list, and update tickets in tenant `one`. A URL selects a tenant; it never grants access to it. A verified caller with no grant sees the same `404` for an existing ticket in tenant `two` as for one that does not exist. The replay uses a separate read-only subject in tenant `two` to confirm that the denied update changed nothing.

The example uses synthetic data and a private Linux gateway. It is not a production login system or a general-purpose protected binder.

## Run the example

Use Blood 0.0.25 on Ubuntu 24.04 x86-64. The hosted job uses Docker, network access to fetch pinned artifacts, and passwordless `sudo -n -u nobody` for the different-UID socket check. The [authenticated ingress replay](../../examples/support-triage/auth-edge/README.md#run-the-replay) lists the gateway pin and runtime tools. From the repository root:

```sh
BLOOD=blood sh examples/support-triage/auth-edge/protected-replay.sh
```

Run on a private workstation or CI runner. The replay creates its own credentials, runs the issuer, verifier, and gateway on loopback, and shuts them down. It does not print credentials or leave a server running.

## Read, list, and update

The replay sends requests like these with a bearer access token it acquires from the test issuer. You do not need to supply a token to the script.

```http
GET /tenants/one/tickets/1 HTTP/1.1
Host: bloodapi.test
Authorization: Bearer <fixture-access-token>
```

`200 OK`

```json
{"id":1,"title":"First","revision":1}
```

`GET /tenants/one/tickets?offset=0&limit=10` returns the visible tickets. The application filters by tenant and resource scope before applying the offset and limit.

```http
POST /tenants/one/tickets/1 HTTP/1.1
Host: bloodapi.test
Authorization: Bearer <fixture-access-token>
Content-Type: application/json

{"title":"Changed"}
```

`200 OK`

```json
{"id":1,"title":"Changed","revision":2}
```

| Request or condition | Result |
| --- | --- |
| No access token, even with a caller-supplied subject header | `401`; the header grants no identity. |
| Authenticated request for a ticket in another tenant | `404`; the response does not reveal whether the ticket exists. |
| Authenticated `HEAD /tenants/one/tickets/1` | `200` with no response body. |
| Authenticated `GET /tenants/one/tickets/not-a-number` | `422`; the route parameter is invalid. |
| Verifier unavailable | The ticket route and readiness return `503`; liveness remains `200`. |

## Keep the gateway and application checks separate

After Oathkeeper checks the token with Hydra, the gateway forwards the verified subject over an owner-only Unix socket. The pinned nginx configuration forwards selected headers rather than passing along the original identity headers or bearer token. BloodAPI combines the verified subject with the configured issuer and checks current grants inside each ticket operation. The [application tests](../../src/authorization/protected_profile_tests.blood) check refusal after a grant is removed and while the policy store is unavailable.

Same-UID processes are in the trust boundary. Keep the example on a private host. Its ticket and grant stores are in memory, so it does not demonstrate durable storage, multi-replica authorization, or production TLS. See the [release requirements](../../SPEC.md) and [compatibility evidence](../compatibility/blood-toolchain.md).
