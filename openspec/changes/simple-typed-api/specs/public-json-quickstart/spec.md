# Public JSON Quickstart

## Purpose

Expose a typed public JSON API with the native Blood route declarations, without duplicating exchange, validation, serving, or OpenAPI wiring in each consumer.

## ADDED Requirements

### Requirement: Compact typed startup

The package SHALL expose a loopback serving entrypoint using an ordinary Blood HTTP app and named typed operation declarations. Application source SHALL NOT be required to install `http.Exchange`, worker, pipe, or SSE layers for buffered public JSON.

#### Scenario: Frozen package consumer
- **WHEN** an independent consumer installs BloodAPI by a Git revision and runs a compact GET and POST app
- **THEN** it serves on loopback with the declared successful statuses and typed JSON field shapes, using no repository-relative framework sources

#### Scenario: Invalid or incomplete registration
- **WHEN** a checked operation names an unknown route, descriptors overlap or duplicate, the inventory misses an app route, or an application route overlaps OpenAPI
- **THEN** the listener refuses to start before accepting requests

### Requirement: Validation and OpenAPI from the same routes

The quickstart entrypoint SHALL use existing BloodAPI checked dispatch. It SHALL serve a generated OpenAPI document at `GET /openapi.json` without adding that transport endpoint to the represented application operation list.

#### Scenario: Checked request and reply
- **WHEN** a POST body is invalid or a handler returns JSON that does not match the declaration
- **THEN** the validation returns the existing correlated Problem Details response, and an invalid request does not reach the handler

#### Scenario: Inspect the document and send a missing route
- **WHEN** a client reads `/openapi.json` then requests a missing route or wrong method
- **THEN** the document describes the tested contract and the missing or wrong-method request receives correlated Problem Details rather than bypassing the checked app
