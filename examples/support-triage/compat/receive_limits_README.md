# C03 receive-boundary candidate probe

A help desk accepting support exports needs to prevent oversized or slow uploads from monopolizing the listener. This standalone loopback fixture ports the receive-limit evidence reviewed at `2e70712d1aeec44fbfb13ce4ffb378f7422992d6`; it does not change BloodAPI or claim a supported production profile.

Install the [pinned Blood compiler](README.md), Clang 16+ on Linux x86-64, upstream Clang 18+ on AArch64, or Apple Clang 17+ on macOS arm64, and Git. With the compiler on `PATH`, run from this directory:

```sh
(
  set -e
  work=$(mktemp -d)
  trap 'rm -r "$work"' EXIT
  blood pkg fetch
  blood --frozen build triage_receive_limits.main -o "$work/listener"
  blood --frozen build triage_receive_limits_check.main -o "$work/check"
  "$work/check" "$work/listener"
)
```

The checker starts the actual listener and uses real loopback sockets. It requires a 1024-byte request head to return `200`, an oversized head to return `431`, 16 header fields including Host to return `200`, and 17 to return `431`. `POST /support/exports` with 256 spaces passes the decoded-size limit and returns `422`; 257 bytes returns `413`, as does a 257-byte decoded chunk. Seven one-byte space chunks with extensions have identical decoded bodies at 512 and 513 framing bytes: the former returns `422`, the latter `413`. A valid `{"queue":"billing"}` request then returns `200` with `"calls":1`, proving none of the rejected requests entered the export service.

The fixture configures a 500 ms read-progress limit and a 1.5 s total receive budget. Stalled incomplete heads and bodies must terminate near the inactivity limit. A header dripping one byte every 100 ms must still terminate near the total budget despite continued progress. A timeout may yield a complete framed HTTP `408`, empty EOF, or connection reset; a close is not a `408` response. The shared observer retains received bytes on EOF and reset, and this checker accepts closure only if that prefix is empty. Timing is checked even when a drip send races closure. Timing windows allow scheduler variance but do not measure production latency.

Separate scripted sockets send a fragmented 408 status line and body, or close with unread client data to produce real TCP resets. The observer must distinguish a complete `Content-Length: 4` response, clean empty EOF, empty reset, and EOF or reset after a partial head or body. The checker accepts only the complete response or empty closure; partial bytes remain observable but never count as a complete response. This tests the parser independently of how the real listener writes its responses.

These observations distinguish decoded body size from chunked **wire framing** and application validation from service invocation. They do not establish exact 1025-byte head behavior, an HTTP error on every timeout, behavior for arbitrary framing, a TLS/proxy boundary, concurrency or memory bounds, or a stable support claim. The fixture can run alone or as part of the shared compatibility replay. Independent review should rerun this command on each intended candidate target and compare actual socket outcomes before making any release claim.
