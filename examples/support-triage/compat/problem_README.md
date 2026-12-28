# Correlated ingress refusal probe

A ticket integration needs stable errors for requests the ingress refuses before Blood runs a handler. This probe uses disposable nginx and Blood listeners bound to loopback. It is not an isolation or production deployment proof.

With the [compatibility prerequisites](README.md), run:

```sh
python3 problem_probe.py --archive /path/to/blood-0.0.25-<target>.tar.gz
```

The probe configures nginx to buffer requests, set a 1 KiB body ceiling, and apply one-second header and body read deadlines. It checks one unique request ID per answered refusal and compares the wire status, media type, problem type, title, and body ID. A valid ticket before and after the refusal matrix confirms no rejected case reached the handler.

Local observation on Blood v0.0.25 and nginx 1.27.4 (macOS arm64): malformed head `400`, body limit `413`, request target limit `414`, header limit `431`, unsupported method `501`. Slow header and body uploads closed after their configured deadlines without an HTTP response. Those observations are timed closes, not passing `408` response claims. A `408` that is emitted must match the same Problem Details contract.

Only nginx-local errors are normalized in this proof; the upstream is a disposable fixture. The profile still requires deployment isolation and full transport boundary evidence before qualification.
