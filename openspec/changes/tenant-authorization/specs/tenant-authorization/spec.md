# Tenant Authorization Delta

## ADDED Requirements

### Requirement: Verify identity at an explicit trust boundary
Protected operations SHALL authenticate through the configured vetted verifier or reject the request. Direct listeners SHALL disregard HTTP identity assertions. Authenticated gateways SHALL remove inbound assertions, replace them with verified identity, and be the only peer able to reach the trusted listener. Verification uncertainty SHALL fail closed.

#### Scenario: Reject forged identity and invalid credentials
- **WHEN** a client supplies identity assertions directly or through the gateway without a valid credential
- **THEN** no protected operation starts and no supplied assertion authenticates the request

#### Scenario: Return an unavailable verification failure
- **WHEN** the configured verifier cannot complete an authentication decision within its budget
- **THEN** the gateway returns unavailable and does not forward the request

#### Scenario: Renew credentials at the issuer
- **WHEN** the caller's access token expires and the configured issuer exchanges a valid refresh token for a new access token
- **THEN** the expired access token and the refresh token are refused by BloodAPI, the new access token is accepted only for the configured audience, and current tenant grants still apply
- **AND** the supported rotation profile rejects reuse of a rotated refresh token at the issuer and observes revocation within its documented window

### Requirement: Authorize tenant and resource for each operation
All operations SHALL require explicit public access or a permission. Resolve current grants for the authenticated principal in the selected tenant; never derive authority from a request path, forwarding metadata, or a token's display fields. Reads, writes, and list queries SHALL apply tenant and resource scope before returning data or applying a side effect.

#### Scenario: Allow a permitted own-tenant operation
- **WHEN** a verified agent reads or updates a ticket within their tenant and permission scope
- **THEN** the operation succeeds and lists include only resources in that scope

#### Scenario: Hide cross-tenant existence
- **WHEN** a verified caller tries to read or update another tenant's existing or absent ticket
- **THEN** responses do not distinguish existing from absent resources, no update occurs, and list results disclose no out-of-scope count, rows, or cursors

#### Scenario: Recheck revoked permission and backing service faults
- **WHEN** a principal's grant was revoked or the policy data source cannot supply current authorization
- **THEN** the operation fails closed even if the credential is still valid
