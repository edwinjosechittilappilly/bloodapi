# Protected Ticket Desk

Run a Blood web app that installs BloodAPI as a pinned Git package. Sign in as one of two synthetic support agents, read a tenant's ticket, and see how the API validates and meters routing requests. The browser gets the actual HTTP status, body, and request ID from each action.

## Run the desk

Use a private Ubuntu 24.04 x86-64 host with [Blood 0.0.25](https://github.com/anomalyco/blood/releases/tag/v0.0.25), Clang 16 or newer, Docker or Podman, Git, curl, jq, OpenSSL, `dpkg-deb`, and GNU `timeout`. The pinned nginx executable needs Ubuntu's `libcrypt1`, `libpcre2-8-0`, `libssl3t64`, and `zlib1g`. Run as a normal user with access to the container engine, not as root.

From `examples/protected-ticket-desk`, fetch dependencies before starting the fixture:

```sh
blood pkg fetch
(cd receiver && blood pkg fetch)
docker pull docker.io/oryd/hydra@sha256:ff67c7fb5f95074fa53374d41151713554960504b340cd3f95b09e65deaea2a9
docker pull docker.io/oryd/oathkeeper@sha256:467329abde34feefca217b7af76fff59e77fe1795a19376e9d479f33c7c198fc
docker pull docker.io/library/nginx@sha256:09369da6b10306312cd908661320086bf87fbae1b6b0c49a1f50ba531fef2eab
curl -fL https://security.ubuntu.com/ubuntu/pool/main/n/nginx/nginx_1.24.0-2ubuntu7.23_amd64.deb \
  -o /tmp/bloodapi-desk-nginx.deb
DESK_NGINX_DEB=/tmp/bloodapi-desk-nginx.deb sh launch.sh
```

Use `podman pull` and set `CONTAINER_ENGINE=podman` for Podman. The launcher verifies the nginx digest before extracting it and uses the locked Blood packages and already fetched images. It prints the local desk URL, normally `http://127.0.0.1:4310`, and the one-run fixture password. Open that URL in a browser, select **Sign in**, and enter the password. Stop the launcher with Ctrl+C.

## Exercise the API

| In the desk | On the wire |
| --- | --- |
| Sign in as `agent-demo` and load ticket 42 in `acme`. | `200`; the ticket is **Billing question**. Hydra issues the token, Oathkeeper verifies it, and the native listener checks the tenant grant. |
| Sign in as `bob` in a separate browser session and load ticket 42 in `other`. | `200`; the ticket is **Technical question**. Request the other tenant and the protected API returns a concealed `404`. |
| Send invalid input for a routing decision. | `422 application/problem+json`; `ticket_id` is a number instead of a string. Match the response's `requestId` to its header. This does not charge the allowance. |
| Evaluate `t-17` as `agent-demo` in `acme` twice. | The first request returns a typed routing result. The next returns `429` and `Retry-After`; **Weekly usage** still shows one charged evaluation. No model is called. |
| Open **OpenAPI**, then sign out. | The generated inventory describes the protected operations. Sign-out removes the local session and clears the protected display. The next protected browser request is `401`. |

`42` is the ticket read fixture's ID; `t-17` is the evaluator's string reference. The example uses different fixture rows for the two contracts to show how each is bound and authorized.

## Find the code

- [`main.blood`](main.blood) wires the same-origin app. [`proxy.blood`](proxy.blood) forwards only the desk operations to the verified gateway.
- [`oauth.blood`](oauth.blood) and [`session.blood`](session.blood) implement the local authorization-code flow and process-local browser session. The browser does not store the OAuth token.
- [`receiver/package.blood`](receiver/package.blood) pins the BloodAPI receiver dependency; [`web/`](web/) is the browser surface.

This is a loopback fixture with in-memory synthetic data and accounts. It does not qualify production authentication, TLS, persisted tickets, or access to real providers. For the small public example, start with [Hello Ticket](../hello-ticket/README.md); for the independent ingress witness, see the [authenticated replay](../support-triage/auth-edge/README.md).
