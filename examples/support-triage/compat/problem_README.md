# Correlated ingress refusal probe

A ticket integration needs stable errors for requests the ingress refuses before Blood runs a handler. This probe uses a disposable loopback nginx listener and a Blood Unix socket under a mode-0700 directory. Both run under the same local account; the probe does not test access by a second account.

Use the [compatibility prerequisites](README.md) and put the pinned Blood v0.0.28 compiler on `PATH`. From this directory:

```sh
scratch=$(mktemp -d)
(
  cd ../typed-http
  blood pkg fetch
  blood --frozen build support_triage.main -o "$scratch/triage"
)
blood pkg fetch
sh problem_check.sh "$scratch/triage"
```

The standalone command uses the example's locked dependency. The [combined replay](README.md) runs the same native checks against the current BloodAPI source.

The probe configures nginx to buffer requests, set a 1 KiB body ceiling, and apply one-second header and body read deadlines. It checks one unique request ID per answered refusal and compares the wire status, media type, problem type, title, and body ID. A valid ticket before and after the refusal matrix confirms no rejected case reached the handler.

Local observation on Blood v0.0.25 and nginx 1.27.4 (macOS arm64): malformed head `400`, body limit `413`, request target limit `414`, header limit `431`, unsupported method `501`. Slow header and body uploads closed after their configured deadlines without an HTTP response. Those observations are timed closes, not passing `408` response claims. A `408` that is emitted must match the same Problem Details contract.

Nginx normalizes its own errors and preserves a typed `422` from the Unix upstream. A duplicate forged request ID is replaced with one ingress-generated ID. For deployment constraints and a sample reply, see the [Problem Details guide](../../../docs/core/problem-details.md).

## Example input and output

The replay sends a ticket request with `Content-Length: 1025`, beyond this fixture's 1 KiB limit. The body never reaches Blood, and nginx responds before the application can evaluate its `Content-Type`.

```http
POST /tickets/42 HTTP/1.1
Host: localhost
Content-Length: 1025
Content-Type: text/plain
```

Expected status: `413`. Expected media type: `application/problem+json`.

```json
{"type":"urn:bloodapi:problem:payload-too-large","title":"Payload Too Large","status":413,"requestId":"4f8fae65762f48f1917f4248bc530008"}
```

The ID is illustrative; the actual value matches the single `X-Request-Id` response header. Run the command above to send the request and assert the result.
