# Spec Delta

## Purpose

Expose a deliberately limited, authorized support queue lookup to independent MCP clients using a single pinned protocol revision.

## ADDED Requirements

### Requirement: B05 pinned transport and validation
The optional MCP host SHALL implement its advertised 2026-07-28 Streamable HTTP profile, validating JSON-RPC and required HTTP/body metadata and Origin before dispatch. It SHALL NOT advertise other revisions, protocol sessions or Last-Event-ID replay.

#### Scenario: Independent client lookup
- **WHEN** an independently developed compatible client lists tools and calls the typed `lookup_queue` with a valid authorized identity
- **THEN** it receives only the permitted queue data using the pinned JSON-RPC response contract.

#### Scenario: Invalid metadata and Origin
- **WHEN** a request has mismatched protocol metadata or a disallowed Origin
- **THEN** it is rejected according to the pinned transport and no tool executes.

#### Scenario: No legacy session or resumption
- **WHEN** a client attempts legacy GET stream or session-based resumption
- **THEN** the host does not establish a legacy stream or claim replay support.

### Requirement: B05 same authorization boundary
The host SHALL expose only explicitly registered read-only tools and apply current principal, tenant and resource authorization independently of protocol transport.

#### Scenario: Denial and assignment exclusion
- **WHEN** a client lacks access to the requested tenant or attempts queue assignment
- **THEN** no protected data or existence signal is returned and no assignment occurs.
