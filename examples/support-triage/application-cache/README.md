# Protected queue catalog

Run two BloodAPI listeners against one PostgreSQL 17.12 primary. A reader can reuse a named queue on either listener. Updates and deletes go through the authority, and revoking the reader's grant hides the queue on the next request.

Use a private Ubuntu 24.04 x86-64 host with [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Clang 16 or newer, Node 22, Docker, Git, curl, jq, OpenSSL, `dpkg-deb`, `lsof`, and GNU `timeout`. The nginx package needs `libcrypt1`, `libpcre2-8-0`, `libssl3t64`, and `zlib1g`. Run as an unprivileged user with access to Docker and `sudo -n -u nobody` for the socket isolation check. The replay fetches pinned container images and nginx and creates its own synthetic tokens.

From the repository root, install the browser used by the [Protected Ticket Desk](../../protected-ticket-desk/README.md), then run the replay:

```sh
cd examples/protected-ticket-desk/browser-check
npm ci --ignore-scripts
npx playwright install --with-deps chromium
pkg=$(node -p 'require.resolve("playwright/package.json")')
export PLAYWRIGHT_MODULE="$(dirname "$pkg")/index.mjs"
cd ../../..
BLOOD=blood bash examples/support-triage/application-cache/replay.sh
```

The replay starts Hydra, Oathkeeper, and two nginx endpoints on loopback. Both BloodAPI processes and the database share a private container network namespace with no published PostgreSQL port. The gateways can reach only the private application sockets. Logs omit bearer tokens. The script removes the processes, private directories, credentials, and database volume on exit.

See the [application cache guide](../../../docs/batteries/application-cache.md) for sample HTTP traffic, cache limits, and failure behavior. The fixture does not qualify production credentials, database TLS, replica promotion, or failover.
