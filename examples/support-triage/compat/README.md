# Support triage compatibility fixture

This directory evaluates the [pinned Blood compiler](../../../docs/releases/preview.md#inspect-a-candidate-without-changing-it) for [M0](../../../SPEC.md#6-delivery-sequence). It is not the installable BloodAPI framework or a production deployment.

Use POSIX shell, Perl, `curl`, `tar`, `git` and a candidate target (macOS arm64 or Linux x86-64). From this directory:

```sh
sh toolchain.sh
```

The harness downloads the public release or snapshots a supplied archive before verifying SHA-256 and executing it. It uses the bundled standard library and fresh build and package caches. It rejects ambient `BLOOD_*` overrides and mismatched manifest pins. Initial package fetch runs against a disposable copy of the manifest and lock. The harness checks that copy against the committed lock and repeats dependency verification in frozen mode. The combined replay prepares one verified compiler and cache for all probes.

To reuse an archive, pass `--archive /path/to/blood-0.0.30-<target>.tar.gz`; the same checksum check applies. To demonstrate rejection before compiler execution, pass `--archive package.lock`. Running with `BLOOD_TOOLCHAIN=0.0.24` also fails instead of switching versions.

Install Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64, plus `lsof`, nginx, `jq` and `unzip`, then run the [native typed ticket](typed_README.md), [ticket contract guard](contract_README.md), [ticket admission](admission_README.md), [receive boundaries](receive_limits_README.md), and [proxy stream](stream_README.md) probes together:

```sh
sh qualify.sh --archive /path/to/blood-0.0.30-<target>.tar.gz
```

Omit `--archive` to download the public release once for the combined replay. To fetch it separately, run `gh release download v0.0.30 -R anomalyco/blood -p 'blood-0.0.30-<target>.tar.gz'`. Substitute `macos-arm64` or `linux-x86_64` for `<target>`. Add `--case registration_probe` (or another printed case name) to run one probe. Harness failures exit nonzero. Lines labelled `FAIL`, `UNQUALIFIED` or `UNTESTED` are evidence about gaps in the candidate, never passing capability claims. See the [compatibility evidence](../../../docs/compatibility/blood-toolchain.md) before reusing a seam.

The combined replay runs the live typed ticket and Hello Ticket checks in Blood. It starts both examples against the current library source, verifies the OpenAPI and HTTP contracts, and checks that invalid replies do not expose internal data. The independent [OpenAPI client replay](../typed-http/README.md#qualification) also runs against the live listener.

The replay also runs the [correlated ingress refusal probe](problem_README.md), which distinguishes HTTP error replies from timed connection closes.
