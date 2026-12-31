# Read a support queue with MCP

This opt-in source-preview fixture exposes one read-only `lookup_queue` tool at `POST /mcp`. It uses synthetic tenants and a private Blood listener behind the same trusted gateway boundary as [protected tickets](../core/authorization.md). It does not assign tickets or call a model.

**Qualification status:** the [hosted Ubuntu real-edge replay](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/53008556514/job/164132348188) passed at server head `ac2f150e8b18147c272cc64d842388360362935e` with the pinned SDK for both tenants. The subsequent schema-witness and protocol-error changes require a new exact-head hosted replay before merge. The examples describe fixture behavior, not production support.

## Run the replay

Use Blood 0.0.25 on an unprivileged Ubuntu 24.04 x86-64 host with the tools and socket-isolation permissions in the [authenticated ingress prerequisites](../../examples/support-triage/auth-edge/README.md#run-the-replay). The MCP replay also needs Node.js 20 or newer and npm. It downloads the pinned nginx package, starts disposable Ory Hydra and Oathkeeper containers, and installs the locked test client in a temporary directory. It creates synthetic credentials and removes them and the fixture services on exit; do not use real tokens or run it on a shared production host.

From the repository root:

```sh
BLOOD=blood BLOODAPI_PROTECTED_MCP=1 \
  sh examples/support-triage/auth-edge/protected-replay.sh
```

To use Podman instead of Docker:

```sh
BLOOD=blood CONTAINER_ENGINE=podman BLOODAPI_PROTECTED_MCP=1 \
  sh examples/support-triage/auth-edge/protected-replay.sh
```

The replay starts and stops its own gateway, so the examples below show its wire format rather than a persistent server to address after the command exits. It runs the official, test-only TypeScript SDK [`@modelcontextprotocol/client@2.6.0`](https://github.com/modelcontextprotocol/typescript-sdk/releases/tag/v2.6.0), from source commit `fae78de4b96fac9a5999e8dbbaf089750e60461f`. The [lockfile](../../examples/support-triage/auth-edge/mcp-client/package-lock.json) pins package integrity and transitive dependencies. The [witness](../../examples/support-triage/auth-edge/mcp-client/witness.mjs) sets `versionNegotiation: { mode: { pin: '2026-07-28' } }`, connects without a cached prior negotiation, then lists and calls the tool with its returned definition for output validation. It fails if the SDK sends `initialize` or another protocol version. A separate raw HTTP replay checks negative cases; neither rewrites SDK protocol headers.

## Discover the host

Every request is a single UTF-8 JSON-RPC object in a POST. The client sends `MCP-Protocol-Version` and `Mcp-Method`, and the version and method must match the body. Each body carries protocol version and client capabilities in `params._meta`.

```http
POST /mcp HTTP/1.1
Authorization: Bearer <fixture-token>
Content-Type: application/json
Accept: application/json, text/event-stream
MCP-Protocol-Version: 2026-07-28
Mcp-Method: server/discover

{"jsonrpc":"2.0","id":1,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}
```

A successful response is `200 OK`, `Content-Type: application/json`, and `Cache-Control: no-store`:

```json
{"jsonrpc":"2.0","id":1,"result":{"resultType":"complete","supportedVersions":["2026-07-28"],"capabilities":{"tools":{}},"ttlMs":0,"cacheScope":"private","_meta":{"io.modelcontextprotocol/serverInfo":{"name":"bloodapi","version":"1.0.0"}}}}
```

`tools/list` uses the same metadata with `Mcp-Method: tools/list`. It returns one descriptor, `lookup_queue`, with `readOnlyHint: true`. Its input schema requires nonempty string `tenant_id` and `queue_id` and rejects additional properties. Its output schema requires nonempty string `queue_id` and `title`. Discovery and list both carry private, zero-TTL cache hints; these hints do not replace authorization or the HTTP `no-store` policy.

## Look up a queue

The fixture grants `agent-demo` access to tenant `acme` and `bob` access to tenant `other`. Both have a queue named `billing`, but their data differs. A tenant selector chooses the scope; it is never evidence of authority. The gateway authenticates each request and the application checks the principal's current tenant grant before accessing a queue.

```http
POST /mcp HTTP/1.1
Authorization: Bearer <agent-demo-fixture-token>
Content-Type: application/json
Accept: application/json, text/event-stream
MCP-Protocol-Version: 2026-07-28
Mcp-Method: tools/call
Mcp-Name: lookup_queue

{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"lookup_queue","arguments":{"tenant_id":"acme","queue_id":"billing"},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}
```

The `200 OK` result includes both text and schema-matching structured content:

```json
{"jsonrpc":"2.0","id":2,"result":{"resultType":"complete","content":[{"type":"text","text":"{\"queue_id\":\"billing\",\"title\":\"Acme billing\"}"}],"structuredContent":{"queue_id":"billing","title":"Acme billing"},"isError":false,"_meta":{"io.modelcontextprotocol/serverInfo":{"name":"bloodapi","version":"1.0.0"}}}}
```

With Bob's fixture token and `tenant_id: "other"`, the structured title is `Other billing`. Agent-demo selecting `other`, or selecting a missing queue in `acme`, gets the same `403` error body for the same request ID:

```json
{"jsonrpc":"2.0","id":2,"error":{"code":-32603,"message":"Queue unavailable"}}
```

## Check refusals and boundaries

| Case | Expected result |
| --- | --- |
| No credential, revoked access token, or forged subject without a credential | `401` at the trusted edge; no queue lookup. An incoming forged subject alongside a valid token is replaced by the verified subject. |
| Another tenant or missing queue | `403`, `Queue unavailable`; no queue data or existence distinction. |
| Missing or mismatched required protocol header, or malformed encoded `Mcp-Name` | `400`, JSON-RPC `Header mismatch` (`-32020`), before lookup. |
| Missing `clientCapabilities` with otherwise valid headers | `400`, `Invalid params` (`-32602`). |
| Matching header and body request an unsupported version | `400`, `Unsupported protocol version` (`-32022`), with `error.data.supported` equal to `["2026-07-28"]`. |
| Invalid JSON | `400`, parse error (`-32700`), without an `id` when the request ID cannot be read. A readable request ID is retained in an error. An unknown method returns `404` and `-32601`. |
| Invalid or unlisted Origin, including `null` | `403`. An absent Origin is allowed for non-browser clients; the fixture allows the exact origin `https://client.example:8443`. |
| `assign_queue`, extra tool arguments, GET, session ID, or `Last-Event-ID` | Unknown tools return `400` with `-32602`. Invalid arguments for `lookup_queue` return `200` with a complete text result and `isError: true`, without a queue lookup. Non-object `arguments` are malformed request parameters and return `400` with `-32602`. GET is not a stream, and session/resumption headers are rejected. |

The edge forwards raw protocol metadata and Origin, including empty and repeated fields, for native validation. It removes the credential, cookie, and recognized identity and forwarding assertions, replacing the subject with the verifier's value over an isolated Unix socket. Other request fields are not identity and must not be used as authority. The fixture's bearer-token verifier is a trusted-edge test setup, **not an MCP OAuth profile**; no MCP OAuth discovery, credential provisioning, or production deployment is claimed. This profile has no protocol sessions, legacy GET stream, resumption, subscriptions, remote tool consumption, or assignment. It returns JSON rather than request-scoped SSE.
