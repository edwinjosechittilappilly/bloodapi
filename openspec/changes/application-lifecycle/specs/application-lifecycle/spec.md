# Application Lifecycle Delta

## Purpose

Keep health, admission and dependency ownership explicit during startup, traffic, dependency outages and rolling shutdowns.

Requirement: [C03 in SPEC.md](https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/SPEC.md). Reference: the support export scenario in the [support-triage examples](https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/examples/support-triage/README.md).

## ADDED Requirements

### Requirement: Register route groups and ordered middleware
The application SHALL compose route groups with deterministic outer-to-inner middleware and unwind only entered middleware in reverse order. Startup SHALL reject overlapping grouped routes, reserved health collisions and invalid policy before listening. Acquired request dependencies SHALL release once their owning work has stopped.

#### Scenario: Exercise grouped route and middleware order
- **WHEN** a request hits a registered export route with global and group middleware
- **THEN** the middleware order is deterministic and the request scope is released exactly once on success or short-circuit

### Requirement: Keep readiness separate from liveness
A running process SHALL report `200` at `GET /health/live`. `GET /health/ready` SHALL return `503` until startup succeeds and while a required dependency is unavailable or admission is stopped. Requests arriving during an unavailable readiness state SHALL NOT enter business handlers.

#### Scenario: Fail and recover a dependency
- **WHEN** an available required dependency becomes unavailable, then recovers before drain
- **THEN** readiness and business admission fail during the outage and recover afterward while liveness remains healthy

### Requirement: Bound admitted work and drain monotonically
The application SHALL enforce documented header, body, request-time, and admission bounds. Admission SHALL be decided atomically with slot reservation after body completion. Drain SHALL refuse new business requests even on already accepted idle connections. A supported profile SHALL prove that timed-out work stops before its scope or slot is released.

#### Scenario: Start a rolling drain during ticket export
- **WHEN** a drain begins while a ticket export is in flight
- **THEN** readiness fails before new business work can enter, liveness stays healthy while answerable, and the admitted export either completes or reaches its bounded timeout without late output
- **AND** incomplete uploads consume transport budget, not execution capacity

### Requirement: Require explicit proxy and origin policy
Direct serving SHALL NOT trust forwarding or proxy identity headers supplied by the client. Only an explicitly configured, isolated proxy boundary SHALL supply trusted forwarding metadata. CORS SHALL be off by default and only allow configured exact origins, methods and headers.

#### Scenario: Reject spoofed metadata and unapproved origins
- **WHEN** direct traffic supplies forged forwarding headers or an unapproved origin requests preflight
- **THEN** the forged metadata is ignored and the response grants no cross-origin permission
- **AND** a configured origin receives the documented preflight response, without giving it authority to bypass admission
