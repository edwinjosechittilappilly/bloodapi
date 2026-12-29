# Proposal

## Why

A support assistant needs a safe, interoperable queue lookup without obtaining assignment authority or another tenant's records. The [MCP tools contract](https://modelcontextprotocol.io/specification/2026-07-28/server/tools) provides the industry interoperability use case, not evidence of product demand.

## What Changes

- B05 opts into pinned 2026-07-28 discovery and a single read-only typed queue tool, with independent-client evidence and an explicitly tenant-authorized trusted-edge path.
- Planning bead `bloodapi-97n.38`; feature `bloodapi-97n.18`. Requires C04, C06 and a reviewed client/auth profile before implementation; remote tool consumption remains disabled.

## Capabilities

### New Capabilities
- `mcp-tool-host`: authorized typed tool exposure using the selected MCP protocol.

### Modified Capabilities
- None.

## Impact

An optional transport, support-triage fixture and guide; no assignment tool, MCP session or application event replay claim. No implementation is authorized by this plan.
