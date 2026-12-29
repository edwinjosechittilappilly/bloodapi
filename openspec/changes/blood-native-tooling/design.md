# Design

## Qualification runner

Verify the downloaded Blood archive before executing it. Keep one pin for the release, source revision, and target digests. A small CI bootstrap can use the host SHA-256 tool and `tar`; all replay orchestration and assertions belong in Blood. Test process ownership, timeout, log collection and cleanup once in the harness. Every native-control and BloodAPI adapter probe keeps an explicit identity and reports the same case outcomes as before, including documented native limitations. Port the wire-boundary evidence from PR #11 rather than merging more Python.

Keep OpenAPI validation and generated client interoperability independent of BloodAPI's schema and dispatch implementation. Pin an independent validator and emit a Blood client from the live OpenAPI document without editing the document or the generated source. Both accepted and refused wire responses must decode and validate. Retain the incumbent gate until the replacement proves parity.

## CI scheduling and elapsed time

PR #13 spent 133 s on the Linux replay step and 148 s on macOS, versus 16 s for the docs job. Superseded PR revisions should stop consuming runners. Measure each native probe, share immutable setup within a target, and reuse identical compiled fixture binaries within one run. If the measured critical path remains long, run independent fixtures in bounded parallel workers with isolated ports, processes, logs and scratch directories. Keep fresh lock/toolchain verification, both target checks, and per-case failure evidence. Do not cache test results or compare unlike run conditions.

## Documentation site

Use a separate locked Blood package and the pinned upstream `md` renderer. Render one catalog of repository Markdown, including example READMEs, into a static site. Validate local pages, assets and fragments; preserve the routes visitors already use. Render navigable HTML and CSS with Blood; use a Blood-built search index and a Blood-authored search implementation. Serve a loopback preview, then publish the validated artifact from `trunk` to GitHub Pages under `/bloodapi/`. No public deployment from PRs. Keep the ink and crimson visual direction and simple, keyboard-accessible navigation.

## Cutover

Run the incumbent and replacement checks on comparable artifacts before removing Python dependencies and commands. A native compiler or runtime seam that blocks an existing case must be documented and resolved before replacing its gate. No change to product release readiness or the supported API contract.
