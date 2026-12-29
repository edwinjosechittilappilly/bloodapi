# Spec Delta

## Purpose

Make authorized business decisions reproducible, typed and explainable without performing the resulting business action.

## ADDED Requirements

### Requirement: C08 pure versioned decision

The system SHALL expose explicitly registered function-backed decisions with typed input and validated typed output, a nonempty immutable decision version, and stable documented reason codes. Evaluation SHALL be deterministic for identical explicit facts and version, SHALL NOT mutate business state, and SHALL NOT require a model or external provider. Version changes SHALL identify changed rules and preserve reproducibility for retained versions.

#### Scenario: Known billing entitlement
- **WHEN** an authorized support agent evaluates ticket `t-17` with known billing category and active billing entitlement under version `1`
- **THEN** the result is `route` to `billing`, with reason `active_billing_entitlement` and decision version `1`, and no ticket or queue changes.

#### Scenario: Unknown facts
- **WHEN** required routing facts are uncertain
- **THEN** evaluation returns the typed `review_required` abstention with a stable reason, not a guessed route.

### Requirement: C08 authorized trusted inputs

The route SHALL treat the tenant selector as untrusted and bind it to current grants for the authenticated issuer, subject and selected tenant before ticket lookup and quota. Client facts SHALL NOT override server-owned values. Missing and cross-tenant resources SHALL be indistinguishable when concealment applies. Invalid input and output SHALL follow C01/C02 error rules.

#### Scenario: Cross-tenant ticket
- **WHEN** an agent evaluates another tenant's ticket ID
- **THEN** the route returns the same `404` Problem Details as an absent ticket, without evaluating it or exposing its existence.

#### Scenario: Same ticket identifier in two tenants
- **WHEN** ticket `t-17` exists in both tenants and the authenticated issuer and subject have a current grant only for `acme`
- **THEN** selecting `acme` uses only its facts, while selecting the other tenant is denied before lookup or quota and cannot reveal that tenant's ticket.

#### Scenario: Integrated quota rejection
- **WHEN** C08 is integrated with C05 and the authorized tenant's quota is exhausted
- **THEN** the response is `429` with `Retry-After` when known and neither evaluator nor judgment is called.

### Requirement: C08 optional typed judgment is not a decision failure

Applications MAY supply a validated typed judgment or a separately injected judgment seam for ambiguous facts; the evaluator itself SHALL remain pure and provider-free. A genuine uncertain judgment SHALL yield review, while judgment timeout, unavailability, refusal or invalid output SHALL remain distinct errors and SHALL NOT become review or a negative judgment. Reasons SHALL identify rules, not private inputs or hidden model reasoning.

#### Scenario: Judgment unavailable
- **WHEN** an explicitly configured judgment dependency fails before a decision is evaluated
- **THEN** the route returns a documented provider-failure Problem Details response and does not return a decision or mutate business state.
