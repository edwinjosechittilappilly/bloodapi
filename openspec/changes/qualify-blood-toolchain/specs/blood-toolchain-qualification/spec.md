## Purpose

Keep the Blood version and its verified compatibility limits explicit before introducing or changing BloodAPI's public contracts.

## ADDED Requirements

### Requirement: Candidate provenance is reproducible
Qualification SHALL bind the toolchain release, source revision, per-platform artifact digest and package dependency lock to its evidence.

#### Scenario: Fresh candidate qualification
- **WHEN** a contributor runs the documented procedure from a clean checkout on a listed candidate platform
- **THEN** it verifies the download checksum before executing the compiler, uses only that compiler and its verified standard library with an empty initial cache, verifies the reported version and uses the committed lock without silently updating it.

#### Scenario: Invalid or unavailable candidate
- **WHEN** an artifact fails digest verification or the platform has no pinned artifact
- **THEN** qualification fails before executing the binary. A stale lock or conflicting toolchain configuration also fails qualification; no case silently switches compiler or reports compatibility.

### Requirement: M0 qualifies typed routing and schema fidelity
The support-triage fixture SHALL probe typed routing, policy before handler entry, and schema fidelity separately from release artifact installation.

#### Scenario: Ticket operation matches its description
- **WHEN** a valid path, query, header and JSON body are sent to a typed operation with a deterministic allowed identity
- **THEN** its status and structured result match the generated contract from the same operation declaration.

#### Scenario: Rejected input and identity do not enter the handler
- **WHEN** authorization fails, the fixture quota is exhausted, or input is invalid
- **THEN** the fixture records the matching recoverable failure and zero handler invocations for each case. Distinguish malformed JSON from a well-formed input that violates the declared schema. A following valid request shows that the listener is still usable.

#### Scenario: Output does not match the declared schema
- **WHEN** the fixture handler supplies a Blood-valid value outside the operation's declared response schema
- **THEN** it records the actual wire response. If the selected path emits the invalid payload, the response-validation seam fails qualification for C01/C02.

#### Scenario: Requests stop at the transport boundary
- **WHEN** a real client triggers a parser refusal, disconnects partway through a reserved body, or makes its first request on a preaccepted socket after drain begins
- **THEN** the fixture records the actual wire refusal, whether a reservation is released, and whether the application admits new work while draining, respectively.

#### Scenario: Upstream metadata fails to describe part of the contract
- **WHEN** schema validation reveals a missing or inaccurate type, binding, status or error description
- **THEN** the report records the failing dimension and whether a thin adapter or upstream change is required before C01/C02 proceed; it does not pass a summary document as complete OpenAPI.

### Requirement: M0 qualifies streaming and runtime boundaries
Qualification SHALL record first-event delivery, producer cancellation, and process-wide failure independently so a fast successful response cannot mask late flushing or missing cleanup.

#### Scenario: A proxy forwards progress before completion
- **WHEN** a real client opens an ephemeral stream through the reference proxy while the producer is still active
- **THEN** it observes a framed progress event before producer completion.

#### Scenario: Peer disconnect releases producer resources
- **WHEN** the client closes its stream after the first event
- **THEN** the producer stops before the configured deadline and a new stream can claim the slot while normal completion of the original producer is held behind a test-controlled signal.

#### Scenario: A stalled reader or drain exercises the chosen stream path
- **WHEN** a client stops reading or a separate control starts drain while a stream is active
- **THEN** the supported transport path demonstrates a bounded send queue, documents the observed drain outcome and meets the configured cleanup deadline. The response carries literal `Cache-Control: no-store` through the proxy.

#### Scenario: Runtime failure is isolated from the test runner
- **WHEN** the fixture triggers a deliberate trap in a compiled child listener while a separate request is already in flight
- **THEN** the harness checks exit status `101`, a trap diagnostic on stderr and collateral connection loss. The result establishes the failure boundary, not production recovery.

### Requirement: Qualification evidence is discoverable
The project SHALL link a runnable example and compatibility evidence from developer docs, with exact candidate, platform, proxy, commands, outcomes and remaining blockers.

#### Scenario: Unsupported capability or platform is recorded
- **WHEN** a probe fails or cannot run on the selected target
- **THEN** it is labelled failed or untested with a reproducer or reason and this target is not advertised as supporting the affected capability.
