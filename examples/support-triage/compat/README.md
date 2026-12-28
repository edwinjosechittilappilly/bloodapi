# Support triage compatibility fixture

This directory evaluates Blood v0.0.25 for [M0](../../../SPEC.md#6-delivery-sequence). It is not the installable BloodAPI framework or a production deployment.

Use Python 3.11+, `curl`, `tar`, `git` and a candidate target (macOS arm64 or Linux x86-64). From this directory:

```sh
python3 toolchain.py
```

The harness downloads the public release, verifies SHA-256 before execution, and uses the bundled standard library. It rejects ambient `BLOOD_*` overrides. Initial package fetch runs with an empty cache and a disposable copy of the manifest and lock, so it cannot rewrite the repo lock. The harness checks that copy against the committed lock and repeats dependency verification in frozen mode before running any supplied Blood command.

To reuse an archive, pass `--archive /path/to/blood-0.0.25-<target>.tar.gz`; the same checksum check applies. To demonstrate rejection before compiler execution, pass `--archive package.lock`. Running with `BLOOD_TOOLCHAIN=0.0.24` also fails instead of switching versions. Building native examples additionally requires a supported Clang toolchain.
