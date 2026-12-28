## Context

BloodAPI has a proposed release contract but no application package yet. [SPEC.md §2](../../../SPEC.md#2-boundary-with-blood) calls for evidence before selecting the HTTP seam. Blood v0.0.25 is the initial candidate, not a production baseline. Its [OpenAPI helper](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/app/api.blood#L154-L174) explicitly calls its output summary-level.

## Goals / Non-Goals

**Goals:** repeatable probes for the candidate's source and wire behavior, actionable blockers, and enough data to choose a supported developer/CI matrix later.

**Non-goals:** a reusable routing layer, a public `POST /tickets` in the framework, live identity or model infrastructure, a performance SLO, or production TLS qualification.

## Decisions

1. **Pin before execution.** The release tag resolves to `427981f4d5a53da52eaa1f70b75170bd23c2de46`. Initial artifact candidates are `blood-0.0.25-macos-arm64.tar.gz` (`d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566`) and `blood-0.0.25-linux-x86_64.tar.gz` (`0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84`), checked against GitHub release metadata. Commit the dependency lock or document and block on an upstream mechanism that cannot be locked. Keep binaries and downloads out of git; avoid installing to global PATH. Rolling versions were rejected because they make a failing experiment hard to reproduce.
2. **Probe one consumer declaration.** Keep fixtures under `examples/support-triage/compat/`. Start with the Blood-native `http.Api` derive, documented middleware/effect entry points and loopback client, with counters for denied and invalid requests. If typed header binding or schemas are missing, record exactly where metadata is lost. Demonstrate only the smallest plausible augmentation without a second route declaration; do not ship it as a stable public API. A success-only request against a separate handwritten schema would answer the wrong question.
3. **Use a real proxy and separate process.** Bind everything to loopback, isolate worker/proxy config and lifecycle, and use nginx with response buffering disabled for the streaming profile. Wait for the first event, close the client, and observe a cleanup signal with a finite deadline. Exercise process traps in a disposable listener. Loopback handler tests alone cannot observe client disconnect propagation, proxy buffering or process-wide exit.
4. **Report the matrix, then gate affected slices.** Put setup and commands next to the fixture, conditions and results under `docs/compatibility/`, and link both from `docs/README.md`. A failing probe is valid discovery, never a passing supported platform. A required source/runtime behavior with no plausible path blocks implementation slices that depend on it. Required CI targets and production load budgets remain unqualified until observed and reviewed.

### Known gaps to probe

- The [generated dispatcher](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/app/derive_api.blood) and [API binding internals](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/internal/api.blood) need explicit checks for malformed JSON versus invalid typed input and invalid handler output. A JSON schema emitted by Blood is not evidence of equivalent validation.
- [Exchange hooks](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/server/exchange.blood) and [reactor admission](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/server/reactor.blood) need real-listener evidence for parser refusals, partial-body disconnect cleanup and a first request on an accepted socket during drain.
- The [SSE writer](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/sse_writer.blood) sets its own cache policy; the [reactor stream drain](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/server/reactor_stream.blood) needs an active-stream test. Probe literal `no-store`, slow-reader backpressure and drain in addition to flush and cancellation. Consider the published pull-stream seam if the built-in SSE writer cannot preserve the required behavior.

## Risks / Trade-offs

- Pin provenance is a checksum against upstream-published releases, not a claim of code audit or production safety.
- Support examples use synthetic values and a deterministic policy fixture. They do not certify credential verification, tenant storage or production admission.
- Local and CI results can diverge. Record OS/architecture, compiler version, proxy version and exact command; an unrun platform remains untested.
- Treat invalid inputs as recoverable failures. Keep deliberate traps in child processes to avoid false suite passes or lost results.

## Migration Plan

No data or public contract migration. Revert the fixture and pin together if the candidate is abandoned; retain the failure evidence when it explains the next choice.
