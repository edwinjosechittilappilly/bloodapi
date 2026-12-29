# Design

## Context

`src/http/dispatch.blood` expects a declared JSON success status and converts other replies to internal errors; `src/http/reply.blood` validates buffered JSON but has no general conditional response helper. C04 authorization and C06 stream work are prerequisites, not already proven by this checkout. The v0.0.25 built-in SSE writer forces `no-cache`; M0's explicit response-head alternative passed a no-store proxy probe but does not qualify the eventual C06 implementation.

## Goals / Non-Goals

Make policy opt-in for truly public representations and sensitive defaults conservative. No internal cache, B06 invalidation, provider reuse or idempotency.

## Decisions

Add a typed conditional response seam that preserves C01 declared outputs and checks current C04 identity, tenant, permission and resource before evaluating validators. Public catalog serialization yields a representation-specific quoted ETag; explicit policy sets a finite freshness/revalidation rule and correct Vary when representation selection requires it. On GET evaluate If-None-Match including lists, wildcard and weak comparison per RFC 9110; match produces 304 with no body and applicable ETag, Cache-Control and Vary; absent or nonmatching returns validated 200. A changed representation changes its validator. Do not use validator matching to bypass permission or resource checks. For protected tickets, default to literal no-store on success and relevant failures; even if a protected helper is explicitly exercised in a fixture, denial always precedes 304. Streams must take the actual C06 response-head path, not only a buffered response helper. No shared cache is installed by this feature.

Example: `GET /categories` returns `200`, `ETag: "catalog-v1"`, `Cache-Control: public, max-age=60`, and `{"categories":["billing"]}`; `If-None-Match: "catalog-v1"` returns 304 with no body and the same metadata. A revoked caller's `GET /tenants/acme/tickets/42` with a matching validator returns the C04 403 or concealed 404 Problem Details, never 304; ticket and SSE responses say `Cache-Control: no-store`.

## Risks / Trade-offs

Authorization and conditional evaluation ordering must stay explicit through every dispatch path. Real proxy tests should exercise cache reuse with two tenants and revocation; configuring a cache for the test is evidence of no reuse, not a production shared-cache claim. Reject or keep the release gate open if actual C06 no-store cannot be preserved.
