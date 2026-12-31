# C04 authenticated ingress candidate

**Status: opt-in preview fixture, not a production profile.** The [tenant authorization guide](../docs/core/authorization.md) covers the runnable protected example. BloodAPI does not parse or verify token signatures in this profile.

## First candidate

Reuse nginx and the private Unix listener. Evaluate Ory Oathkeeper's decision API with the `oauth2_introspection` authenticator and one real OAuth issuer, initially a private Ory Hydra fixture. The [Oathkeeper decision API](https://www.ory.com/docs/network/oathkeeper#access-control-decision-api) returns a status and response headers derived from the matched rule. Use its authenticated subject as the only assertion nginx forwards, not a client header or the incoming bearer token. Oathkeeper may use `X-Forwarded-*` to choose a rule; the decision subrequest must be built from trusted proxy values and an explicit header allowlist.

The [introspection authenticator](https://www.ory.com/docs/oathkeeper/pipeline/authn#oauth2_introspection) documents issuer and audience allowlists, required scope, explicit token source, bounded HTTP requests and optional caching. Set one issuer, one API audience, one required API scope, bearer tokens only from `Authorization`, and disable caching. Confirm the exact released version implements those documented settings. Use the issuer's access-token result, not an ID token, refresh token, or a mere `token_type_hint`: [RFC 7662](https://www.rfc-editor.org/rfc/rfc7662.html#section-2.1) permits the server to ignore that hint. Protect the introspection endpoint and its credentials according to [RFC 7662 sections 2 and 4](https://www.rfc-editor.org/rfc/rfc7662.html#section-4).

## Alternatives

- Direct JWT validation in a gateway can avoid a remote lookup on every request. It would need a separately qualified issuer, access-token claim contract, key refresh and revocation behavior. It does not meet this slice's remote introspection plan without an explicit design update.
- Passing an asserted user from nginx without a vetted verifier is not an option. A local verifier double is useful for deterministic failure cases but cannot qualify the profile.

## Observed loopback result

Hydra and Oathkeeper `v26.2.0` (arm64 containers) worked with nginx 1.27.4 and the Blood v0.0.25 Hello Ticket example. Hydra issued a bearer access token with the expected issuer, audience, and `tickets:read` scope. Oathkeeper denied a request containing an asserted subject but no bearer token (`401`). With the real token, it returned the verified client subject, replacing the supplied value. Through nginx, valid traffic reached Blood (`201`); missing credentials returned `401` and a stopped verifier returned `503`. nginx recorded no upstream request for either refusal.

The released Oathkeeper configuration rejected the newer documented `http_client` field. This experiment used the release's `retry.give_up_after` setting and bounded nginx proxy reads. It used a client-credentials token, test-only issuer settings, and a loopback TCP application listener. It did **not** qualify refresh rotation, the private Unix boundary for protected routes, or tenant authorization.

## Protected ticket composition

The experimental protected ticket listener creates its own exclusive `0700`
directory beneath the fixed sticky `/tmp` root, announces the Unix socket to its
same-UID launcher, and accepts no caller-chosen socket path. Same-UID processes
are trusted. It uses the configured issuer plus the gateway's canonical subject assertion.
Its synthetic in-memory repository resolves current grants during each scoped
read, list, or update; list offsets apply after scope filtering. The private
binder is not a public general-purpose authenticated binder. The existing
direct and public binders continue to reject protected operations.

On Blood v0.0.25, a local Unix-socket replay observed public `/health/live`
without an assertion, an allowed ticket read, list, and update for the synthetic
`agent-demo` grant, and `401` for a missing assertion. This was not a gateway or
issuer qualification. The protected nginx generator composes the existing
pinned edge. Its opt-in verifier rules authenticate tenant paths by original
method and write a method-specific marker that the gateway checks before
forwarding; the application then determines route and parameter errors.
The protected real-issuer replay is:

```sh
BLOOD=/path/to/blood sh examples/support-triage/auth-edge/protected-replay.sh
```

It refuses unsupported hosts or missing prerequisites. It requires the pinned
Ubuntu 24.04 x86-64 gateway profile, a working container engine, and passwordless
`sudo` to test a different UID. The [hosted Ubuntu replay](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/52897727682/job/163764814466) passed different-UID denial, protected read/list/update, forged and missing credential refusal, method-specific verification, health readiness and route errors, verifier outage, and SIGTERM socket cleanup. The direct and protected fixtures are separate; production deployments remain unqualified. SIGKILL cannot run application cleanup. Do not expose either fixture or treat the synthetic grant as production configuration.

## Scope limits

The [identity-only replay](../examples/support-triage/auth-edge/README.md) separately tests wrong issuer and audience, access-token expiry, renewal, revocation, and verifier failure without forwarding. A verifier outage is distinct from an application failure: the [nginx auth request module](https://nginx.org/en/docs/http/ngx_http_auth_request_module.html) allows 2xx, forwards 401 or 403, and treats other verifier statuses as errors.

The pinned nginx replay qualifies Ubuntu 24.04 x86-64 only. The macOS compatibility matrix does not exercise that gateway. Production TLS, persistent grants, deployment hardening, and additional gateway platforms need separate evidence.
