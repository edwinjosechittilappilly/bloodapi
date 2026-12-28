# Problem Details Delta

## Purpose

Give support integrations stable, safe HTTP failures with a correlation ID so clients can act on errors and operators can trace them without receiving rejected or secret data.

Requirement: [C02 in SPEC.md](https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/SPEC.md). Reference: [support-triage ticket intake and error handling](https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/examples/support-triage/README.md).

## ADDED Requirements

### Requirement: Map application failures to stable problems
The application SHALL return RFC 9457 `application/problem+json` with a stable type and title, a `status` equal to the HTTP status, and a request correlation ID. C01 JSON Pointer and parameter error locations SHALL remain compatible.

#### Scenario: Classify invalid ticket requests
- **WHEN** a fully received ticket representation is malformed, unsupported, or invalid against its typed contract
- **THEN** the reply is `400`, `415`, or `422` respectively, documented field errors remain stable, and the handler is not invoked

#### Scenario: Preserve authorization and conflict semantics
- **WHEN** typed policy or state reports missing or invalid credentials, denial, concealed resource, or an idempotency or state conflict
- **THEN** the adapter returns `401` with a valid `WWW-Authenticate` challenge, `403`, uniform `404`, or `409` respectively
- **AND** a concealed resource matches a nonexistent resource in status, headers and problem fields except for fresh correlation metadata

### Requirement: Correlate answered ingress refusals
On the supported ingress profile, the server SHALL use documented Problem Details for answered malformed request, request deadline, excessive body, excessive headers, and unsupported method refusals. The adapter SHALL not promise a response on a connection already closed or when no safe HTTP response is possible.

#### Scenario: Reject framing and configured limit failures
- **WHEN** a request is refused by the advertised ingress before its head or body reaches application dispatch
- **THEN** the response uses the status, problem type, and correlation policy verified for that case in the supported profile's wire matrix, and the handler is not invoked
- **AND** a missing or failed case prevents qualifying the ingress profile

#### Scenario: Enforce error precedence
- **WHEN** the ingress refuses a request for a transport limit before handing it to the application
- **THEN** the transport refusal takes precedence over body media and schema errors
- **AND** a complete request rejected by the application is classified by media type first, JSON syntax second, and typed validation third

### Requirement: Keep correlation server controlled and errors redacted
The correlation identifier SHALL be generated within the supported server or trusted ingress, and SHALL be identical in the response header and problem body. Caller-provided identity or correlation values SHALL NOT be trusted. Internal failures SHALL NOT expose the original response, rejected input, internal exceptions, or credentials in the response or default logs.

#### Scenario: Trace a redacted invalid result
- **WHEN** a request supplies a forged correlation header and the handler produces an invalid result containing a synthetic canary
- **THEN** the response is a generic `500` problem with a fresh correlated ID
- **AND** no forged identifier or canary appears in the reply or default logs
