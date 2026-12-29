# Spec Delta

## Purpose

Offer opt-in, versioned and bounded prompt-backed HTTP operations with typed, validated results and independently qualified provider integrations.

## ADDED Requirements

### Requirement: B01a reviewed immutable prompt and typed invocation

The system SHALL require typed endpoint registration and a prompt revision separate from HTTP version. An approved persistent release manifest SHALL bind each revision name to its exact template and output-schema artifact digest across releases. Deployment SHALL reject mismatches, even if only one altered artifact is present. Server configuration SHALL select provider, model, deadline and input/output budgets; callers SHALL NOT override them.

#### Scenario: Frozen revision
- **WHEN** a later release contains only a modified artifact under an existing revision name
- **THEN** comparison with the approved prior release manifest fails deployment rather than silently changing that revision.

### Requirement: B01a exact outbound projection

The application SHALL approve an exact outbound field allowlist and construct provider input solely from those typed fields and the reviewed template. Credentials, identity assertions and unapproved ticket fields SHALL NOT appear in payloads, default logs or traces. JSON and streaming SHALL authenticate, authorize tenant and resource, apply tenant quota and enforce budgets before inference. Missing required approved fields SHALL fail before a provider call.

#### Scenario: Scope the same ticket ID through the gateway
- **WHEN** JSON and SSE callers select a tenant using `X-Tenant-ID` and the same ticket ID exists in two tenants
- **THEN** the route allowlist forwards the selector as untrusted data, the application checks the verified principal's current tenant grant, and the allowed call uses only the selected tenant's data. An unauthorized selector is refused before lookup, quota debit or inference.

#### Scenario: Secret canary
- **WHEN** a ticket includes an internal note and credential canary not in the allowlist
- **THEN** neither appears in the captured provider request or default logs, while approved message text does.

### Requirement: B01a typed results and accurate failures

A final response SHALL pass the output schema before success. A valid uncertain judgment SHALL be `review_required`; refusal, invalid output, exhausted budget, deadline and unavailability SHALL have distinct documented outcomes, never fabricated classifications or abstentions. Record reported usage distinctly from missing usage, and revision and model without raw content by default. The deterministic fake SHALL allow all these cases without credentials.

#### Scenario: Invalid provider output
- **WHEN** the fake returns malformed JSON or a category outside the declared enum
- **THEN** the endpoint returns a redacted typed provider-output failure and no classification.

#### Scenario: Refusal and abstention differ
- **WHEN** a model refuses rather than supplying a valid uncertain judgment
- **THEN** the endpoint returns a refusal failure, not `review_required`.

### Requirement: B01b bounded ephemeral streaming

The streaming endpoint SHALL follow C06: bounded buffering, backpressure, deadline, heartbeat, disconnect cancellation and capacity release. Partial events SHALL NOT constitute results; the operator SHALL explicitly approve their visibility before enabling them. A validated final success or typed terminal error SHALL end the stream where possible; EOF without success is incomplete. After a visible event it SHALL NOT retry inference. Before headers it SHALL use ordinary HTTP errors.

#### Scenario: Invalid final value after visible delta
- **WHEN** a visible partial event is followed by malformed final model output
- **THEN** the stream emits a typed terminal invalid-output error if possible, stops, and makes no retry or success event.

#### Scenario: Disconnect
- **WHEN** a client disconnects through the reference proxy during inference
- **THEN** inference is cancelled, its slot is released and no retry occurs.

#### Scenario: Proxy denial and outbound projection
- **WHEN** an unauthorized or over-budget request is sent through the reference proxy
- **THEN** it is refused before inference and sends no provider payload; an allowed stream sends only approved fields.

### Requirement: B01c qualified live provider

Before live support, operators SHALL approve one provider/model, credentials, TLS egress, outbound fields and retention/deletion policy. A real-provider evaluation SHALL use a versioned labeled corpus and pre-approved quality, cost and latency thresholds. Evidence SHALL record revisions, model, dataset, sample count, metrics, failures, actual usage and date. Missing, skipped, failed or unmeasurable gates SHALL NOT pass. Core and fake tests SHALL NOT require credentials.

#### Scenario: Qualification unavailable
- **WHEN** approved credentials or required retention and eval decisions are unavailable
- **THEN** live-provider qualification remains unpassed and excluded from release claims while credential-free core and fake-provider tests remain runnable.

#### Scenario: Live streaming qualification
- **WHEN** the supported profile claims live streaming
- **THEN** independent real-provider tests observe partials, validate the terminal result and demonstrate upstream cancellation on proxy disconnect; otherwise no live streaming support is claimed.

#### Scenario: Evaluation denominators and capability grants
- **WHEN** evaluating the JSON corpus
- **THEN** the report counts every labeled case, including expected review, unexpected abstention and provider failure, with explicit scoring denominators and missing usage separate from measured usage.
- **AND** only the standalone live-adapter consumer receives the capabilities required for live egress and credentials; core and fake runs require neither grant.
