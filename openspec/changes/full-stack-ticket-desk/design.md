# Design

## Context

Hello Ticket proves the Git package works independently. The opt-in protected fixture proves a real Hydra issuer and Oathkeeper verifier pass only verified identity through nginx into a private Blood listener. Its replay is not a browser session. Build the desk on that boundary instead of adding a fake browser-side auth layer.

## Goals / Non-Goals

**Goals:** Start the example from a checkout, sign in as either synthetic identity, view the current tenant's fixture ticket, evaluate provider-free routing, inspect current weekly usage and read the typed OpenAPI inventory. An intentional invalid request shows real Problem Details. Preserve the original examples.

**Non-goals:** Production sign-in, deployment, TLS, shared quotas, persisted ticket history, or a real data/model connection. No C06 or B01 dependency to start the protected desk.

## Decisions

1. Use Blood for the native app and an explicit `bloodapi` Git dependency with a frozen lock. Bind the app publicly only on loopback; the protected receiver stays on its owner-only Unix socket. Serve same-origin static HTML, CSS, and a small browser module without third-party browser dependencies.
2. Reuse the pinned OAuth issuer and gateway from the qualified fixture. Add a genuine authorization-code exchange for two synthetic identities in an opt-in local consent fixture. Bind the flow to the initiating browser and exact callback; the native app stores short-lived tokens server-side and issues only an opaque session cookie. Browser input is never a bearer, subject header, trusted callback URL, or authorization grant.
3. Keep a route and header allowlist between the UI and the qualified ingress. A tenant selector is untrusted and the actual protected receiver enforces current grants. Use explicit same-origin checks for state-changing actions and handle logout and issuer revocation without falling back to an offline identity.
4. Use the app's registered operations to generate OpenAPI. The browser's last-response panel shows actual method, path, status, safe request ID, and response body. Two tenants intentionally use ticket 42; no account gets a cross-tenant ticket or usage. Derive fixture-only views from existing APIs, not synthetic client-side responses.
5. Keep the established Blood-inspired ink and crimson system. Put the working desk and sign-in status above the methodology; place links to deeper standalone guides and published evidence below the example. Layout: primary ticket/actions on the left, a last-response panel on the right, stacked by task order on narrow screens.

## Risks / Trade-offs

A genuine issuer is slower to set up than the Hello Ticket example; keep the small package example first and keep prerequisites explicit. Loopback HTTP and fixture identities are not safe substitutes for production TLS or login. Package only exact reviewed capabilities; do not bypass the package with checkout-relative framework source or falsely advertise a pending route. Avoid duplicating shared launcher logic where the existing exact replays can retain their contract.
