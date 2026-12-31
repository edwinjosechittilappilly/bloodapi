# Blood v0.0.25 compatibility evidence

This is the M0 investigation for [BloodAPI's upstream boundary](../../SPEC.md#2-boundary-with-blood). A replay that completes successfully records observations, including negative ones. It does not qualify a platform or permit a release while required seams remain blocked.

## Reproduce

From a clean checkout, follow the [compatibility fixture instructions](../../examples/support-triage/compat/README.md) for Git, Clang, nginx and the other host tools. The shell driver runs native Blood probes that bind only loopback, use synthetic requests and need no identity or model provider. The candidate is GitHub release `v0.0.25`, source `427981f4d5a53da52eaa1f70b75170bd23c2de46`; the committed package lock verifies five first-party dependencies. The harness rejects unpinned archive bytes and ambient Blood toolchain overrides before execution.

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

## Try Blood v0.0.26

BloodAPI's preview still pins Blood v0.0.25. We rehearsed [Blood v0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26) on macOS arm64. Check the [Blood changelog](https://blood-lang.org/changelog) for upstream changes before starting.

Compare the archive's SHA-256 with the digest published for the release asset, then extract the whole archive, including its store and migrations. In a clean, disposable worktree, change `blood026` below to the binary in that directory. The command uses fresh caches and ignores inherited Blood and Git environment overrides.

```sh
(
  set -eu
  blood026=/absolute/path/to/extracted/blood
  test -x "$blood026"
  scratch=$(mktemp -d)
  mkdir "$scratch/home"
  env -i PATH="$PATH" HOME="$scratch/home" BLOOD_TOOLCHAIN=local \
    BLOOD_CACHE_DIR="$scratch/cache" BLOOD_PKG_CACHE="$scratch/packages" \
    XDG_CACHE_HOME="$scratch/xdg" sh -eu -s "$blood026" <<'SH'
blood=$1
test -z "$(git status --porcelain --untracked-files=all)"
"$blood" pkg update
"$blood" rewrite --to 0.0.26 --from 0.0.25
test "$(git status --porcelain --untracked-files=all)" = ' M package.lock'
"$blood" rewrite --to 0.0.26 --from 0.0.25 --apply --allow-dirty
"$blood" pkg fetch
"$blood" --frozen check
SH
)
```

The dry rewrite proposed changing `workspace.blood`. Applying it without `--allow-dirty` refused the expected `package.lock` change; allow only that exact dirty state. Review the rewritten pin and the upstream `http.ParamValue` migration advisory before using the candidate.

The frozen check and seven scoped contract tests passed on macOS arm64. The rehearsal did not run the full Linux or wire compatibility matrix. A green rehearsal does not move the release pin: keep the original worktree on v0.0.25 and use it to return to the validated checkout.

## RC benchmark decision

A short, non-proxied development run on the local M2 Max sent 24 `POST /tickets/42?priority=2` requests with `{"title":"reference"}` and four clients. All returned `201`. Observed p95 was 3.02 ms; listener RSS sampled at the end was 2,672 KiB. Neither is a production result or a peak-memory measurement.

Reviewed RC pilot (`bloodapi-97n.3.9`): Apple M2 Max, macOS 27.2.1, nginx 1.27.4 without streaming buffers, and the pin being evaluated for release. Run three repetitions per case, with 5 s warmup and 30 s measurement each:

- Ticket case: 16 closed-loop clients, a 1 KiB request and a new HTTP connection per request. Record response p95, achieved request rate, sample count and unexpected failures.
- SSE case: repeatedly open a single private stream through nginx, read one complete SSE frame, abort and time the next admitted stream. Report time to first frame and abort-to-admission separately. The reference fixture admits one stream; a future multistream profile needs its own fixture and workload.
- Record maximum sampled listener RSS with the sampling interval. Keep deliberate contention responses separate from unexpected failures. Zero unexpected failures is a functional gate. Treat 25 ms ticket p95, 100 ms first-frame p95, 128 MiB maximum sampled RSS and 1 s slot recovery as provisional ceilings to calibrate with the three pilot runs, not thresholds proven by the small baseline.

A production profile must qualify its own limits, hardware and observed supervisor recovery. This proposal does not make a production SLA.
