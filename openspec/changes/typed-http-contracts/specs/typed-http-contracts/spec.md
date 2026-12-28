# Typed HTTP Contracts Delta

## Purpose

Let service authors declare a typed HTTP operation once so request handling, validation, OpenAPI, and generated clients agree on its public contract.

Requirement: [C01 in SPEC.md](https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/SPEC.md). Reference use case: [support ticket intake and client-visible errors](https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/examples/support-triage/README.md).

## ADDED Requirements

### Requirement: Register one typed contract per operation
For C01, an operation declaration SHALL identify method, path, stable operation ID, access policy, input bindings and schemas, and documented response status codes, media types, and schemas. Conflicting or unsupported registrations SHALL fail before listening.

#### Scenario: Register independent operations
- **WHEN** an application registers ticket creation and a read operation with distinct method/path pairs and operation IDs
- **THEN** both routes retain their own binding rules, schemas, and response metadata regardless of registration order

#### Scenario: Reject ambiguous registration
- **WHEN** two operations reuse an ID or have overlapping templates for the same method, or a declaration uses an unsupported binding, schema, or access policy
- **THEN** startup fails with a diagnostic identifying the registration and no listener is opened

#### Scenario: Refuse policy without enforcement
- **WHEN** an operation does not explicitly opt into public access, or declares a protected policy not supported by this package slice
- **THEN** startup fails and no document advertises an unimplemented security scheme

#### Scenario: Detect structural path conflicts
- **WHEN** two same-method templates can match a common path, including renamed placeholders or a literal where the other template accepts a parameter
- **THEN** startup rejects the pair
- **AND** operations on the same path with different methods remain separately registrable

### Requirement: Validate before executing a typed operation
The server SHALL bind declared path, query, header, and JSON body inputs and validate them before invoking the handler. Failed input SHALL return a documented problem with stable error codes and locations, without exposing the rejected values.

#### Scenario: Create a ticket with declared bindings
- **WHEN** a client sends a valid path ID, query priority, declared header, and JSON ticket fields
- **THEN** the handler receives the four typed inputs once and the client receives the declared success status and body

#### Scenario: Reject malformed or invalid input
- **WHEN** a complete `application/json` body fails JSON syntax parsing, or a typed request has a missing, duplicated, ill-typed, or schema-invalid binding
- **THEN** the syntax failure gets `400`, validation failures get `422`, and the handler is not invoked
- **AND** `400` carries `invalid_json` with root pointer `""`; `422` uses `required`, `multiple_values`, `invalid_type`, or `constraint_violation`

#### Scenario: Validate Unicode input length
- **WHEN** a complete JSON string body field contains one Unicode code point against a declared minimum of two
- **THEN** it returns `422` with `constraint_violation` at the field's JSON Pointer before handler entry, while a two-code-point value satisfies the length constraint

#### Scenario: Bind singleton query and header fields
- **WHEN** a header is supplied with different casing, or a singleton header or query parameter is repeated
- **THEN** the distinctly cased single header binds by its declared wire name and repeated values are rejected rather than selecting a winner

#### Scenario: Distinguish unsupported media from malformed JSON
- **WHEN** a complete body uses an unsupported media type on an operation with JSON input
- **THEN** the operation returns a documented `415` problem without parsing it as JSON or invoking the handler

### Requirement: Reject invalid structured output before emission
The server SHALL validate a documented structured buffered response before emission. If result validation fails, the server SHALL send a redacted `500` Problem Details response, never the invalid response or its values in default logs.

#### Scenario: Refuse a result outside the response schema
- **WHEN** a ticket handler returns a payload with an empty title against a declared minimum length of one
- **THEN** the client receives a redacted `500` with `application/problem+json` and neither the rejected body nor its values are emitted or logged

#### Scenario: Measure string constraints by code points
- **WHEN** a response title contains only one Unicode code point (even if encoded as multiple bytes or UTF-16 units) against a minimum length of two
- **THEN** that output is rejected, while a two-code-point title passes the constraint

### Requirement: Publish the buffered operation problem shape
Problems produced by C01 SHALL use `application/problem+json` with `type`, `title`, and integer `status`. They SHALL omit `detail` and rejected values. Only `400` and `422` carry a nonempty `errors` array; each item has `code` and either `pointer` or the pair `in` and `name`.

#### Scenario: Match status, type, and title
- **WHEN** a matched buffered operation produces a problem it documents
- **THEN** its HTTP status and JSON `status` agree, and it uses these stable values:

| status | type | title |
| --- | --- | --- |
| 400 | `urn:bloodapi:problem:invalid-json` | `Bad Request` |
| 415 | `urn:bloodapi:problem:unsupported-media-type` | `Unsupported Media Type` |
| 422 | `urn:bloodapi:problem:invalid-input` | `Unprocessable Content` |
| 500 | `urn:bloodapi:problem:internal-error` | `Internal Server Error` |

#### Scenario: Encode stable error locations
- **WHEN** an error concerns JSON content or a path, query, or header parameter
- **THEN** the item includes `pointer` using RFC 6901 for JSON content, or `in` (`path`, `query`, or `header`) with `name` equal to the declared wire name for a parameter

### Requirement: Render interoperable OpenAPI from registrations
The same registrations SHALL produce a deterministic OpenAPI 3.1 document with operation IDs, binding names and locations, access metadata, and request, success, and error media types and schemas that match exercised behavior.

#### Scenario: Generate and run a client against the ticket API
- **WHEN** a developer validates the emitted document independently and generates a Python client without hand patching its output
- **THEN** that client creates a ticket and parses a documented validation problem on a rejected request
- **AND** a separate wire test confirms status, media type, bindings, schemas, and redaction without using route internals as its expected values
- **AND** the document declares the applicable `400`, `415`, `422`, and `500` problem responses, using `application/problem+json`, with applicable body schemas and stable status and title fields

#### Scenario: Render without registration order drift
- **WHEN** the same supported, nonconflicting contracts are registered in reverse order
- **THEN** rendering emits the same OpenAPI document and the same operations remain reachable
