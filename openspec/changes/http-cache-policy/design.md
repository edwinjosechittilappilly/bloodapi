# Design

## Context

`src/http/dispatch.blood` expects a declared JSON success status and converts other replies to internal errors; `src/http/reply.blood` validates buffered JSON but has no general conditional response helper. C04 authorization and C06 stream work are prerequisites, not already proven by this checkout. The v0.0.25 built-in SSE writer forces `no-cache`; M0's explicit response-head alternative passed a no-store proxy probe but does not qualify the eventual C06 implementation.

## Goals / Non-Goals

Make policy opt-in for truly public representations and sensitive defaults conservative. No internal cache, B06 invalidation, provider reuse or idempotency.

## Decisions

Add a typed conditional response seam that preserves C01 declared outputs and checks current C04 identity, tenant, permission and resource before evaluating validators. Public catalog serialization yields a representation-specific quoted ETag; explicit policy sets a finite freshness/revalidation rule and correct Vary when representation selection requires it. On GET evaluate If-None-Match including lists, wildcard and weak comparison per RFC 9110; match produces 304 with no body and applicable ETag, Cache-Control and Vary; absent or nonmatching returns validated 200. A changed representation changes its validator. Do not use validator matching to bypass permission or resource checks. For protected tickets, default to literal no-store on success and relevant failures; even if a protected helper is explicitly exercised in a fixture, denial always precedes 304. Streams must take the actual C06 response-head path, not only a buffered response helper. No shared cache is installed by this feature.

`GET /categories` returns `200`, `ETag: "catalog-v1-default"`, `Cache-Control: public, max-age=0, must-revalidate`, `Vary: X-Catalog-View`, and `{"category":"billing"}`. The exact `alternate` selector has different bytes and a separate tag. Both tags change when the catalog advances; the fixture sends identity encoding. `If-None-Match` with the current tag returns `304` with the same metadata and no body. A revoked caller's `GET /tenants/acme/tickets/42` with a matching validator returns the C04 403 or concealed 404 Problem Details, never 304; sensitive ticket and SSE responses carry `Cache-Control: no-store`.

The qualified edge must explicitly allow `If-None-Match` while continuing to strip identity headers. Exercise a protected ticket with no-store, first obtaining and matching its validator through that edge; then revoke permission and repeat the identical conditional request, asserting no validator on the denial. A test-only client may supply the validator; no-store prohibits caching, not conditional requests. Declare 304 without a response body in the same operation metadata used to generate OpenAPI, and compare it with the actual wire. On catalog change, old-tag-only revalidation must yield 200; separately exercise wildcard and a list containing the current tag as 304, avoiding a false change test caused by a matching wildcard or current tag.

## Risks / Trade-offs

Authorization and conditional evaluation ordering must stay explicit through every dispatch path. Real proxy tests should exercise cache reuse with two tenants and revocation; configuring a cache for the test is evidence of no reuse, not a production shared-cache claim. Reject or keep the release gate open if actual C06 no-store cannot be preserved.
