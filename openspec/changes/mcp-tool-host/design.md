# Design

## Context

SPEC B05 selects [MCP 2026-07-28 Streamable HTTP](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http) and [tools](https://modelcontextprotocol.io/specification/2026-07-28/server/tools); `research/feature-exploration.md` distinguishes this from older MCP sessions and app event replay. C04/C06 must land before implementation.

## Goals / Non-Goals

**Goals:** Export one typed safe lookup through the same application authorization as REST, verifiable by an independently developed client over real HTTP.

**Non-Goals:** Older revisions, remote tool consumption, assignment, subscription notifications, durable application replay, or a claim of OAuth support.

## Decisions

Pin protocol `2026-07-28` only. Select the existing C04 trusted-edge authentication profile: vetted gateway verifies bearer identity, strips caller-supplied identity assertions, and reaches the listener over an exclusive authenticated boundary. Recheck principal, tenant and queue permission on every call. Do not support OAuth as an MCP profile unless separately designed and independently tested for discovery and audience rejection.

The endpoint accepts a single UTF-8 JSON-RPC request per POST. Validate JSON-RPC shape and supported version, `MCP-Protocol-Version`, `Mcp-Method`, `Mcp-Name` when applicable, and their required request-body metadata correspondence under the pinned spec; reject mismatches and malformed requests without dispatch. Provide tools/list and tools/call for `lookup_queue` only. The selected release has no protocol session ID or GET event stream, and no `Last-Event-ID` resumption; do not import 2025 behavior. JSON responses are sufficient for the lookup; if request-scoped SSE is used, closing it cancels work. Do not advertise unsupported operations or revisions. The independent client must be separately maintained from server implementation and pinned by version or source revision; identify an actual compatible release in the MCP profile decision, or use a separately implemented protocol client pinned by source revision. No existing client compatibility is asserted until tested.

Illustrative call after profile setup:

```http
POST /mcp HTTP/1.1
Authorization: Bearer fixture-reader
Content-Type: application/json
Accept: application/json, text/event-stream
MCP-Protocol-Version: 2026-07-28
Mcp-Method: tools/call
Mcp-Name: lookup_queue

{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"lookup_queue","arguments":{"queue_id":"billing"},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientInfo":{"name":"fixture-client","version":"1"},"io.modelcontextprotocol/clientCapabilities":{}}}}
```

`200` returns `{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"{\"queue_id\":\"billing\"}"}],"isError":false}}`. A header/body version mismatch returns HTTP `400` with the pinned `HeaderMismatch` JSON-RPC error; invalid Origin returns `403`; unauthorized/cross-tenant lookup yields no queue data or existence leak.

## Risks / Trade-offs

The pinned revision differs materially from older SDKs; compatibility must be demonstrated rather than inferred. A gateway identity profile must be independently qualified before support, and transport conformance never grants tool permission.
