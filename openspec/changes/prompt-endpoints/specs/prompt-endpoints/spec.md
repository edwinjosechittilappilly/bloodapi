# Spec Delta

## Purpose

Offer opt-in, versioned and bounded prompt-backed HTTP operations with typed, validated results and independently qualified provider integrations.

## ADDED Requirements

### Requirement: B01a reviewed immutable prompt and typed invocation

The system SHALL require explicit endpoint registration with typed input and output and an immutable prompt revision separate from the HTTP version. A revision SHALL identify its exact template and output schema; registering different content under the same revision SHALL fail. Server configuration SHALL select the permitted provider, model, deadline and input/output budgets; callers SHALL NOT override them. The route SHALL authorize and apply tenant quotas before invoking the provider.

#### Scenario: Frozen revision
- **WHEN** a deployment attempts to register altered template or schema content under an existing revision
- **THEN** registration fails instead of silently changing that revision.

### Requirement: B01a exact outbound projection

The application SHALL explicitly approve an exact outbound field allowlist, construct provider input solely from those typed fields and the reviewed template, and exclude credentials, identity assertions and every unapproved ticket field from provider payloads, default logs and traces. Tenant and authorization context SHALL be applied locally, not accepted from request data. A missing required approved field SHALL fail before a provider call.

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

The streaming endpoint SHALL follow C06: bounded buffering, backpressure, deadline, heartbeat, disconnect cancellation and capacity release. Events before validation SHALL be identified as partial, not results. It SHALL emit a validated final success or a typed terminal error where possible; EOF without success is incomplete. After a client-visible event it SHALL NOT retry inference, including on another provider. Before headers it SHALL use ordinary HTTP errors.

#### Scenario: Invalid final value after visible delta
- **WHEN** a visible partial event is followed by malformed final model output
- **THEN** the stream emits a typed terminal invalid-output error if possible, stops, and makes no retry or success event.

#### Scenario: Disconnect
- **WHEN** a client disconnects through the reference proxy during inference
- **THEN** inference is cancelled, its slot is released and no retry occurs.

### Requirement: B01c qualified live provider

Before live support, operators SHALL approve one provider/model, credentials, TLS egress, outbound fields and retention/deletion policy. A real-provider evaluation SHALL use a versioned labeled corpus and pre-approved quality, cost and latency thresholds. Evidence SHALL record revisions, model, dataset, sample count, metrics, failures, actual usage and date. Missing, skipped, failed or unmeasurable gates SHALL NOT pass. Core and fake tests SHALL NOT require credentials.

#### Scenario: Qualification unavailable
- **WHEN** approved credentials or required retention and eval decisions are unavailable
- **THEN** live-provider qualification remains unpassed and excluded from release claims while credential-free core and fake-provider tests remain runnable.
