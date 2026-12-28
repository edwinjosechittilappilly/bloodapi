# BloodAPI

<img src="docs/assets/banner.svg" alt="BloodAPI: typed HTTP for Blood, from route declarations to checked inputs and outputs and generated clients" width="920">

[![Source preview](docs/assets/badges/preview.svg)](SPEC.md)
[![Workflow: Slipway](docs/assets/badges/slipway.svg)](docs/agents/quickstart.md)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

BloodAPI is a code-first HTTP framework for [Anomaly's Blood](https://github.com/anomalyco/blood). Declare typed routes, validate buffered JSON, and generate an OpenAPI 3.1 document from the same operation metadata.

**Status:** source preview on Blood v0.0.25. No published package or production support yet. The reference example uses synthetic data and needs no accounts or credentials.

## Quick start

On macOS arm64 or Linux x86-64, install Python 3.11+, `uv`, Clang, nginx, `lsof`, Git, `curl`, and `tar`. From the repository root:

```sh
cd examples/support-triage/compat
python3 qualify.py
```

If you already have the Blood release archive, pass `--archive /path/to/archive.tar.gz`. The replay verifies the archive, builds a disposable loopback listener, validates the emitted OpenAPI, and runs a generated Python client. It prints:

```text
PASS independent OpenAPI validator and generated Python client over loopback
```

To send your own requests, follow the [typed ticket example](examples/support-triage/typed-http/README.md). For example, `POST /tickets/42?priority=2` with `X-Tenant: demo` and `{"title":"Printer jam"}` returns `201` with the typed ticket. A numeric title returns `422` with an error at `/title`. The example header is synthetic, not authentication.

## Documentation

- [Typed HTTP operations](docs/core/typed-http.md): registration, supported schemas, and checked output.
- [Problem Details](docs/core/problem-details.md): structured errors, request IDs, and an ingress replay.
- [Support triage examples](examples/support-triage/README.md): runnable scenarios with inputs and expected outputs.
- [Compatibility evidence](docs/compatibility/blood-toolchain.md): tested candidates and known gaps.
- [Release specification](SPEC.md) and [delivery plan](docs/delivery-plan.md): scope and release gates. [Research](research/) explains the planned agent, prompt, and decision integrations.

## Contributing

- [Repository layout](docs/repository-layout.md): where the package, tests, examples, and plans live.
- [Agent quickstart](docs/agents/quickstart.md): locate the next ready task and its acceptance checks before editing.

This Apache-2.0 repository is private. Invited contributors can follow the [contributing guide](CONTRIBUTING.md). Report vulnerabilities using the [security policy](SECURITY.md).

Licensed under the [Apache License 2.0](LICENSE).
