# Verify a help desk caller at the gateway

A help desk needs to know who is calling before it looks up a ticket. This qualification fixture runs a real [Ory Hydra issuer](https://github.com/ory/hydra/releases/tag/v26.2.0), [Ory Oathkeeper verifier](https://github.com/ory/oathkeeper/releases/tag/v26.2.0), nginx, and a Blood listener. Both Ory images are pinned by digest. The gateway checks access tokens and passes only the verified subject to the Blood listener over a private Unix socket. The example uses one synthetic agent, `agent-demo`, and no external accounts.

This fixture proves the identity boundary. It does not grant tenant roles, authorize access to real tickets, or provide a production login system. Its loopback HTTP and in-memory issuer settings are for testing only. For the separate fixture that checks current application grants, see [Authorize help desk tickets by tenant](../../../docs/core/authorization.md).

## Run the replay

The replay targets Ubuntu 24.04 x86-64 only; macOS is not supported by this replay. Use Blood 0.0.28, a Docker or Podman daemon, `curl`, `dpkg-deb`, `jq`, `lsof`, `openssl`, GNU `timeout`, and the Ubuntu runtime libraries `libcrypt1`, `libpcre2-8-0`, `libssl3t64`, and `zlib1g`. Run as an unprivileged user who can use passwordless `sudo -n -u nobody` for the socket-isolation control. The earlier hosted Ubuntu job exercised the same control on Blood 0.0.25; no hosted 0.0.28 result is claimed. The replay fails if it cannot switch users, acquire the pin, or run it; it never substitutes host nginx.

The replay downloads [Ubuntu security package nginx 1.24.0-2ubuntu7.23 for amd64](https://launchpad.net/ubuntu/+source/nginx/1.24.0-2ubuntu7.23) from `security.ubuntu.com` and verifies SHA-256 `55446abb0bdac0866b0d0d8df09cdee2ebcd575e89b985531329bf19b89615d3` from the [Ubuntu noble-security package index](https://security.ubuntu.com/ubuntu/dists/noble-security/main/binary-amd64/Packages.gz) before extracting it into a disposable directory. It does not install packages on the host. This pins the nginx executable, not the host's shared libraries, kernel, container engine, or Blood runtime. The Ubuntu repository may eventually remove this revision; acquisition then fails closed and requires a reviewed pin update. Monitor Ubuntu security advisories and requalify updated builds rather than treating the pin as permanently secure.

The pinned executable and real-issuer replay passed on Blood 0.0.25 in the [hosted Ubuntu job](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/52897727682/job/163764814466). The macOS arm64 replay refuses to run the Ubuntu profile and exits with status 2.

```sh
cd examples/support-triage/auth-edge
sh replay.sh
# If you run Podman instead of Docker:
CONTAINER_ENGINE=podman sh replay.sh
```

The replay generates its own OAuth credentials, starts local services on available ports, and deletes its scratch directory and containers. It prints outcomes instead of tokens. You do not need to paste a bearer token or keep a service running.

## Requests and results

The replay sends `GET /tickets/42` to the gateway. A valid access token for this API returns `200` with the body `agent-demo`, even if the incoming request includes `X-BloodAPI-Subject: forged`. With no access token, the same request returns `401`, `WWW-Authenticate: Bearer realm="bloodapi"`, and a response like this:

```json
{
  "type": "urn:bloodapi:problem:invalid-credentials",
  "title": "Unauthorized",
  "status": 401,
  "requestId": "035cd47059a949a8a80b5b4fd2f94b43"
}
```

| Replay case | Expected result |
| --- | --- |
| Valid access token for the configured issuer and `tickets` audience | `200`; the listener sees `agent-demo`. |
| A forged subject without credentials, wrong issuer or audience, expired access token, or refresh token used as a bearer | `401`; the ticket handler does not run. |
| Refresh at the issuer after the access token expires | A new access token returns `200`. The rotated refresh token cannot be used again. |
| The issuer acknowledges access-token revocation | The next ticket request returns `401`. Verifier caching is disabled. |
| The verifier times out, stops, or reports success without a valid subject | `503`; no request reaches the Blood ticket listener. `GET /health/live` remains `200`. |
| The application returns `500` for the intentional failure case | `500`; the gateway does not relabel it as an authentication outage. |
| Direct HTTP sends a subject header, or another local UID tries to open the private socket | Direct HTTP returns `401`. The listener owner can connect to the Unix socket; the other UID receives `EACCES`. |

Anyone running under the same UID as the private listener is in its trust boundary. Hydra's test admin port is published only on host loopback, where other local users can reach it. Run the fixture on a private workstation or runner, never on a shared production host. This is a preview fixture, not production TLS qualification; application permission checks, production TLS, tenant-scoped data access, and a production gateway deployment are separate release gates. No Blood native cryptography is used as the security boundary. See the [tenant authorization plan](../../../openspec/changes/tenant-authorization/proposal.md).
