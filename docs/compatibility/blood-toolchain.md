# Blood toolchain compatibility evidence

This is the M0 investigation for [BloodAPI's upstream boundary](../../SPEC.md#2-boundary-with-blood). A replay that completes successfully records observations, including negative ones. It does not qualify a platform or permit a release while required seams remain blocked.

## Reproduce

To replay the current [Blood v0.0.29](https://github.com/anomalyco/blood/releases/tag/v0.0.29) fixture, follow the [compatibility instructions](../../examples/support-triage/compat/README.md). The official source is `e81cbcb1b714fe58b5f7105029795fb684385674`; the prior v0.0.28 source is `c3b7430d145ebedb7248e0b92a86780d14c8c211`. The historical observations below concern v0.0.25 (`427981f4d5a53da52eaa1f70b75170bd23c2de46`) unless stated otherwise.

The standalone [SQLite](../../research/durable-run-storage.md), [Redis](../../research/b06-redis-quota-decision.md), and [PostgreSQL](../../research/postgres-native-qualification/result.txt) research fixtures keep their original Blood v0.0.25 pins. Use a separate v0.0.25 archive for those experiments. The framework pin does not carry their storage observations forward or qualify a storage adapter.

Local replay ran on an Apple M2 Max with macOS 27.2.1, Apple Clang 17.0.0 and nginx 1.27.4. The [qualification workflow](../../.github/workflows/blood-qualification.yml) replayed both fixtures at `df0fe4f4fc` on [macOS 15 arm64](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/52286874087/job/161700420251) (Apple Clang 17.0.0, nginx 1.31.11) and [Ubuntu 24.04 x86-64](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/52286874087/job/161700420662) (Clang 18.1.3, nginx 1.24.0). Both logs contain `FAIL cache-no-store: [b'no-cache']` and `PASS private-cache-no-store: [b'no-store']`. Both also report mismatches for malformed JSON, declared `minLength`, partial reservation release, and admission during drain. Those observations come from the logs, not the green job status. Neither runner is an advertised production platform.

## Decisions from the probes

| Seam | Observation and consequence |
| --- | --- |
| Compiler and package graph | Blood reported `0.0.25` (store vintage `#e480e909`). Empty-cache package fetch populated five verified dependencies without changing the locked manifest projection, then frozen validation passed. Corrupt bytes and a conflicting toolchain override were rejected. |
| Typed route | A generated ticket route bound path, query, header and JSON fields on a real listener and returned the intended status. Reuse is plausible; the route fixture does not establish complete validation or production identity. See the [typed probe](../../examples/support-triage/compat/typed_README.md). |
| OpenAPI and errors | The native summary omits request/response schemas and bindings despite retained endpoint descriptors. The native fixture also emits schema-invalid success, returns `422` for both malformed JSON and well-formed invalid input, and writes plain-text parser refusals. The [ticket contract guard](../../examples/support-triage/compat/contract_README.md) tests application-level syntax classification and rejection of one schema-invalid result before emission. OpenAPI augmentation, general validation and parser refusal mapping remain open (`bloodapi-97n.3.6`, `bloodapi-97n.3.7`). |
| Admission and cleanup | The native probe's Exchange close hook did not release a reservation after an interrupted body, and an already accepted idle socket received `201` after drain began. The [ticket admission probe](../../examples/support-triage/compat/admission_README.md) uses a head admission flag and synchronous completed-body ownership. It checks that a partial body does not block a complete ticket, validation failure releases the slot, and a late head gets a closed `503` while an earlier admitted body can finish. This leaves transport resource bounds and production worker policy to C03/C05 (`bloodapi-97n.3.11`). |
| Proxied SSE | The native writer emitted `no-cache`. An alternate head using public Blood API preserved `no-store` for early progress, a stalled-reader flood and drain. Disconnect and 4 KiB queue overflow released the slot. Drain produced EOF and a separate shutdown cleanup callback; neither is a terminal success event. C06/C07 still need the complete product event and lifecycle tests (`bloodapi-97n.3.8`). See the [stream probe](../../examples/support-triage/compat/stream_README.md). |
| Trap boundary | The compiled child reported the trap, exited `101` and disconnected an unrelated active stream. This proves a process-wide failure boundary, not automatic recovery. A production profile must separately instrument and limit failure impact. |

### Candidate paths for the next probe

- **C01/C02:** Enrich OpenAPI from [`ApiContract.endpoints`](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/app/api.blood#L112-L175), not a second route declaration. A follow-up must show how each referenced DTO schema resolves and how invalid output gets rejected before any response is sent. Do not infer malformed JSON from text in a 422 response. Either expose stable decode failure categories before dispatch or prove a bounded validation seam. The [documented Exchange hook](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/http/server/exchange.blood#L188-L238) excludes parser refusals; require a supported typed refusal response hook or an upstream change before promising parity for parser-generated errors.
- **C03/C05:** Close application admission monotonically in `check_head` before starting reactor drain; readiness alone does not reject work on already accepted sockets. Acquire execution slots only after a body is complete, then release via the owning execution scope. Cap sockets, partial bodies and bytes at the transport boundary instead of reserving execution slots in `check_head`. The follow-up must show both denied post-drain work and normal admission after a partial-body disconnect. This is a proposed adapter approach, not an observed pass.

## Historical v0.0.26 comparison

The [compiler comparison workflow](../../.github/workflows/blood-candidate-qualification.yml) was designed to check Blood 0.0.26 against 0.0.25 from the same reviewed `trunk` commit. It preserves the original checkout and uses a clean active-pin checkout for rollback. It does not qualify the v0.0.28 candidate. Its historical dispatch was:

```sh
gh workflow run blood-candidate-qualification.yml --ref trunk -f source_sha="$reviewed_sha"
```

The two hosted targets retain native wire observations, migration logs, the strict docs and frozen Git consumer results, and the rollback check. Only the current run attempt can supply the two receipts. A complete failing comparison records `unqualified`; an incomplete run cannot qualify either compiler. Review the evidence and upstream migration advisories before proposing a separate pin change. The workflow cannot promote a compiler, deploy Pages, or publish a release.

The local macOS arm64 comparison at `86d4d787194467dbe19df0031ac95723b7ae0dd4` recorded `unqualified`. The candidate and untouched rollback matched the active pin's OpenAPI and normalized 201/422 exchanges. Both native stream and isolated cancellation probes ran. The compiler still reported the unresolved `http.ParamValue` rewrite advisory, so the passing wire observations do not qualify 0.0.26.

## Historical Blood v0.0.26 rehearsal

At the time, BloodAPI pinned Blood v0.0.25. We rehearsed [Blood v0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26) on macOS arm64. Check the [Blood changelog](https://blood-lang.org/changelog) for upstream changes before starting.

To repeat the historical rehearsal, use a clean checkout of the v0.0.25 baseline on macOS arm64 or Linux x86-64:

```sh
sh tools/replay-blood-026.sh > /tmp/blood-migration-evidence.txt 2>&1
```

Write the evidence file outside the checkout: untracked files are rejected. The runner needs Git, curl, tar, a SHA-256 utility and the normal Blood build prerequisites. It verifies the upstream tag's source commit and the published target archive digest, extracts the complete archive, and runs from a fresh detached clone with isolated home and caches. It prints the source revision, artifact digest, lockfile diff, dry rewrite and applied diff. An optional archive path allows replaying downloaded bytes; the same pinned digest is enforced. The temporary checkout and caches are removed on exit; the original checkout and pin are never changed. Preserve the output as review evidence, and inspect the upstream upgrade guide separately.

The dry rewrite proposed changing `workspace.blood`. Applying it without `--allow-dirty` refused the expected `package.lock` change; allow only that exact dirty state. Review the rewritten pin and the upstream `http.ParamValue` migration advisory before using the candidate.

The frozen check and seven scoped contract tests passed on macOS arm64. A subsequent isolated runner replay at BloodAPI revision `9b85b0ad7c0bd02be7da7ee8c97d01923cf79d90` verified upstream source `5e39bf1df33b6f948a10ad29dc8060682bf0233d` and the macOS archive SHA-256 `d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028`. Package update changed the five dependency locks; the dry and applied rewrite changed only the workspace pin and reported the `http.ParamValue` advisory. Fetch verified five dependencies and frozen check passed. Separate runs rejected an incorrect archive digest and an untracked file before migration. The rehearsal did not run the full Linux or wire compatibility matrix. A green rehearsal does not move the release pin: keep the original worktree on its then-current v0.0.25 pin and use it to return to the validated checkout.

## RC benchmark decision

A short, non-proxied development run on the local M2 Max sent 24 `POST /tickets/42?priority=2` requests with `{"title":"reference"}` and four clients. All returned `201`. Observed p95 was 3.02 ms; listener RSS sampled at the end was 2,672 KiB. Neither is a production result or a peak-memory measurement.

Reviewed RC pilot (`bloodapi-97n.3.9`): Apple M2 Max, macOS 27.2.1, nginx 1.27.4 without streaming buffers, and the pin being evaluated for release. Run three repetitions per case, with 5 s warmup and 30 s measurement each:

- Ticket case: 16 closed-loop clients, a 1 KiB request and a new HTTP connection per request. Record response p95, achieved request rate, sample count and unexpected failures.
- SSE case: repeatedly open a single private stream through nginx, read one complete SSE frame, abort and time the next admitted stream. Report time to first frame and abort-to-admission separately. The reference fixture admits one stream; a future multistream profile needs its own fixture and workload.
- Record maximum sampled listener RSS with the sampling interval. Keep deliberate contention responses separate from unexpected failures. Zero unexpected failures is a functional gate. Treat 25 ms ticket p95, 100 ms first-frame p95, 128 MiB maximum sampled RSS and 1 s slot recovery as provisional ceilings to calibrate with the three pilot runs, not thresholds proven by the small baseline.

A production profile must qualify its own limits, hardware and observed supervisor recovery. This proposal does not make a production SLA.
