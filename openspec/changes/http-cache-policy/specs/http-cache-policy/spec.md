# Spec Delta

## Purpose

Make public catalog revalidation efficient while protecting tenant-specific responses and live streams from caching.

## ADDED Requirements

### Requirement: C07 eligible conditional GET

The system SHALL offer explicit cache policy for eligible GET representations and evaluate entity tags under HTTP semantics, preserving correct cache metadata. Unchanged public representations SHALL return a bodyless 304, not a replayed body. The same operation declaration SHALL describe the emitted bodyless 304 in OpenAPI.

#### Scenario: Catalog revalidation
- **WHEN** a client GETs the public category catalog and repeats the GET with its matching If-None-Match validator
- **THEN** the first response is 200 with ETag and explicit public policy, and the second is bodyless 304 with the applicable validator and cache metadata.

#### Scenario: Changed or nonmatching representation
- **WHEN** the catalog changes or If-None-Match does not match
- **THEN** the server returns 200 with the current representation and validator.

### Requirement: C07 authorization before validators

The system SHALL authenticate and authorize the current tenant and resource before evaluating a protected representation's validator; all sensitive responses, including ticket responses and live streams, SHALL carry literal Cache-Control: no-store and SHALL NOT be shared-cacheable. The supported authenticated edge SHALL forward the allowed If-None-Match header.

#### Scenario: Revoked permission
- **WHEN** an authorized caller through the qualified edge obtains a protected ticket validator, confirms a matching conditional response, and repeats the identical request after permission is revoked
- **THEN** the caller receives the applicable C04 denial rather than 304, with no validator or representation disclosed and ticket responses retaining no-store.

#### Scenario: No shared reuse
- **WHEN** clients request tenant tickets or live SSE through the reference proxy
- **THEN** the wire response carries no-store and no tenant can receive another tenant's representation through shared reuse.
