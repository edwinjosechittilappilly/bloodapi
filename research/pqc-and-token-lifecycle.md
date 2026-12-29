# Transport security and OAuth token lifecycle

## Hybrid TLS at the gateway

Use a maintained TLS gateway rather than adding cryptographic algorithms to BloodAPI. A hybrid TLS 1.3 key exchange can protect one network hop; that result does not establish post-quantum certificate signatures, JWTs, webhooks, stored data, or any other hop. See the [OpenSSL group configuration](https://docs.openssl.org/3.5/man3/SSL_CONF_cmd/) and [NIST FIPS 203](https://csrc.nist.gov/pubs/fips/203/final).

An isolated macOS loopback check used nginx 1.27.4 running with OpenSSL 3.6.1 and the OpenSSL 4.1.0 command-line client. nginx offered `X25519MLKEM768:X25519` under TLS 1.3. The client verified the temporary localhost certificate and reported the actual negotiated group in each run. Both HTTP requests reached the Blood v0.0.25 Hello Ticket API:

| Client offer | Negotiated group | Response |
| --- | --- | --- |
| `X25519MLKEM768` | `X25519MLKEM768` | `201 Created` |
| `X25519` | `X25519` | `201 Created` |

This is ingress compatibility evidence only. The loopback upstream was plaintext; it was not a production authenticated deployment. To qualify a supported profile, pin the gateway and client versions, prove each production network hop, and confirm the deployed policy either permits fallback or refuses incompatible clients as configured. Record handshake errors and negotiated groups without logging tokens or identifying data. Run the [production release gates](../SPEC.md#7-release-decision) separately, including overload, drain, recovery, and rollback.

## Refresh, rotation, and revocation

BloodAPI is a resource server. The OAuth issuer is responsible for minting and refreshing tokens. A sign-in client submits refresh tokens only to the configured issuer, never to BloodAPI, an MCP tool, or a webhook. For public clients, the issuer uses refresh-token rotation or sender constraints as specified in [OAuth Security BCP §4.14](https://www.rfc-editor.org/rfc/rfc9700.html#section-4.14.2).

Qualify the issuer-backed profile with a real integration replay: an expired access token fails, a renewed access token succeeds for the same intended audience, and a refresh token submitted to the resource API fails. For a rotation profile, presenting an already rotated refresh token to the issuer must fail according to its documented policy. Revoked access must stop working within the published profile window; do not silently prolong it with verifier caching. Application grant revocation is separate: fresh credentials never restore a revoked tenant role. Do not store refresh tokens or log raw credentials in the framework.
