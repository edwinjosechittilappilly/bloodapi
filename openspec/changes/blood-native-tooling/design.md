# Design

## Qualification runner

Verify the downloaded Blood archive before executing it. Use the incumbent Blood v0.0.25 release manifest, including source revision and archive digests, on Ubuntu 24.04 x86-64 and macOS 15 arm64. A small POSIX shell bootstrap can use the host SHA-256 tool and `tar`; replay orchestration and assertions belong in Blood. Test process ownership, timeout, log collection and cleanup. Port the reviewed wire-boundary cases from unmerged PR #11 at `2e70712d1aeec44fbfb13ce4ffb378f7422992d6` rather than merging its Python changes.

Keep OpenAPI validation and generated client interoperability independent of BloodAPI's schema and dispatch implementation. Decision Bead `bloodapi-97n.29.1` pins the independent validator and Blood client generator before task 1.5. Emit a Blood client from the live OpenAPI document without editing the document or the generated source. Both accepted and refused wire responses must decode and validate. Retain the incumbent gate until the replacement proves parity.

### Case ledger

| Incumbent source / probe ID | Native task |
| --- | --- |
| `toolchain.py`, `qualify.reject`, `registration_probe` | 1.1: host/pins, checksum and errors, frozen package setup and registration wire checks |
| `typed_probe`, `contract_probe`, `admission_probe` | 1.2: typed requests and policy, adapter status and redaction, admission and late/draining connections |
| `problem_probe`, `problem_nginx`, `stream_probe` | 1.3: real proxy refusals, forwarding, timeout, early delivery, overflow, disconnect, cleanup and trap |
| `lifecycle_probe` and the pinned PR #11 inputs | 1.4: startup, expiry, CORS, cumulative receive, execution and cooperative drain |
| `core_probe`, `typed-http/client_check.py` | 1.5: live JSON and emitted schemas, generated consumer and independent validation |
| `qualify.replay_core` | 1.6: frozen root-level Blood test inventory |

Retain original subcases and wire checks within every probe ID. Compare each incumbent and replacement outcome on the same archive digest and target before cutover. A formerly passing case becoming unsupported blocks the cutover; record it and assign an owner Bead. The migrated files are the eleven Python files in `examples/support-triage/compat/` and the Python client and its requirements in `examples/support-triage/typed-http/`. The separate site work removes `site/docs_links.py` and its MkDocs requirements.

## CI scheduling and elapsed time

PR #13 spent 133 s on the Linux replay step and 148 s on macOS, versus 16 s for the docs job. Superseded PR revisions should stop consuming runners. Measure each native probe, share immutable setup within a target, and reuse identical compiled fixture binaries within one run. If the measured critical path remains long, run independent fixtures in bounded parallel workers with isolated ports, processes, logs and scratch directories. Keep fresh lock/toolchain verification, both target checks, and per-case failure evidence. Do not cache test results or compare unlike run conditions.

## Documentation site

Use a separate locked Blood package and the pinned upstream `md` renderer. Render one catalog of repository Markdown, including example READMEs, into a static site. Validate local pages, assets and fragments; preserve the routes visitors already use. Render navigable HTML and CSS with Blood; use a Blood-built search index and a Blood-authored search implementation. Serve a loopback preview, then publish the validated artifact from `trunk` to GitHub Pages under `/bloodapi/`. No public deployment from PRs. Keep the ink and crimson visual direction and simple, keyboard-accessible navigation.

## Cutover

Run the incumbent and replacement checks on comparable artifacts before removing Python dependencies and commands. A native compiler or runtime seam that blocks an existing case must be documented and resolved before replacing its gate. No change to product release readiness or the supported API contract.
