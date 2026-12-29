# Spec Delta

## Purpose

Expose a deliberately limited, authorized support queue lookup to independent MCP clients using a single pinned protocol revision.

## ADDED Requirements

### Requirement: B05 pinned transport and validation
The optional MCP host SHALL implement its advertised 2026-07-28 Streamable HTTP profile, validating JSON-RPC and required HTTP/body metadata and Origin before dispatch. It SHALL NOT advertise other revisions, protocol sessions or Last-Event-ID replay.

#### Scenario: Invalid metadata and Origin
- **WHEN** a request has mismatched protocol metadata or a disallowed Origin
- **THEN** it is rejected according to the pinned transport and no tool executes.

### Requirement: B05 discovery and complete results
The host SHALL implement `server/discover` and report only the pinned revision and tools capability. Complete discovery and tool-list results SHALL carry `resultType: "complete"`, `ttlMs: 0` and `cacheScope: "private"`. Other successful complete results SHALL include `resultType: "complete"` in the matching JSON-RPC response envelope.

#### Scenario: Independent client lookup
- **WHEN** an independently developed compatible client discovers the server, lists tools and calls the typed `lookup_queue` over real HTTP with a valid authorized identity
- **THEN** discovery reports only the pinned revision and tools capability, discovery and list carry the required caching hints, and the call returns only permitted queue data in the pinned complete-result envelope.

#### Scenario: No legacy session or resumption
- **WHEN** a client attempts legacy GET stream or session-based resumption
- **THEN** the host does not establish a legacy stream or claim replay support.

### Requirement: B05 same authorization boundary
The host SHALL expose only explicitly registered read-only tools and authorize the authenticated principal against the explicit tenant selector and queue on every call; the selector SHALL NOT grant authority. The trusted gateway SHALL forward `MCP-Protocol-Version`, `Mcp-Method`, applicable `Mcp-Name` and `Origin` while stripping caller-supplied identity assertions.

#### Scenario: Denial and assignment exclusion
- **WHEN** two tenants each have the same queue ID and a principal selects their own tenant, then the other tenant, or attempts queue assignment
- **THEN** only the authorized tenant's data is returned, the other tenant yields no data or existence signal, and no assignment occurs.

#### Scenario: Trusted edge preserves validation
- **WHEN** an independent client sends a valid request through the gateway or sends mismatched metadata, invalid Origin or forged identity headers
- **THEN** the valid request succeeds with required protocol headers intact, invalid metadata and Origin are refused, and forged identity cannot authenticate or alter tenant authorization.
