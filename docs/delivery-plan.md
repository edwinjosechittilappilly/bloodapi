# BloodAPI delivery plan

Source: [SPEC.md](../SPEC.md). Tracking: Beads epic `bloodapi-97n`. Use this document for merge ordering; the approved OpenSpec change owns each slice's detailed behavior and test cases. Existing [support triage scenarios](../examples/support-triage/README.md) are planning examples until backed by executable fixtures.

## PR sequence and acceptance

Each row has its own delivery PR, runnable support-triage example or repeatable compatibility fixture, and linked guide. Keep shared example code on one application path. A feature's worktree owns its tests, example changes and guide; the integration owner updates the shared `docs/README.md` and `examples/support-triage/README.md` links. Open concurrent branches only when their files and pending contracts are independent, and refresh branches before merge.

| Slice | Prerequisites | Example under `examples/support-triage/` and narrow acceptance | Guide under `docs/` |
| --- | --- | --- | --- |
| M0 `qualify-blood-toolchain` | Reviewed plan | `compat/`: pinned toolchain, typed bind and schema, denial/quota, real proxy progress and cancellation, process trap boundary | `compatibility/blood-toolchain.md` |
| C01 `typed-http-contracts` | M0 schema and route seams, declaration decision | Typed ticket creation; clean consumer, real listener, loopback, generated external OpenAPI client and rejected invalid input/output with the minimum Problem Details contract needed for this route | `core/typed-http.md` |
| C02 `problem-details` | C01; M0 error seam | Complete public status mapping on real listeners, including parser-level refusals. Assert a stable field location and code, no mutation, and no sensitive details in response or logs | `core/problem-details.md` |
| C03 `application-lifecycle` | C01, C02 | Drain a ticket export; new work refused, admitted work finishes or times out; trusted proxy and CORS checks | `core/lifecycle.md` |
| C04 `tenant-authorization` | C01, C02, C03 | Protected ticket access fails closed; cross-tenant read/write/list concealed; real gateway trust boundary exercised | `core/tenant-authorization.md` |
| C05 `admission-limits` | C03, C04 | Configurable weekly Free/Pro allowances and per-principal overrides; same-route tenant isolation, self usage and reset, tier changes without refills, `429` and `Retry-After` separate from overload `503` | `core/limits.md` |
| C08 `typed-decisions` | C01, C02, C04 | Ticket-routing endpoint is pure; decision table, abstention, denied resource and judgment-provider failure with deterministic fixtures | `core/decisions.md` |
| C06 `ephemeral-sse` | M0 streaming seam; M1 | Support export progress arrives before completion; final result is explicit; proxy truncation, slow-reader, cancellation and cleanup | `core/streaming.md` |
| C07 `http-cache-policy` | M1, C06 | Public category ETag and bodyless `304`; revocation beats revalidation; tickets and live streams `no-store` | `core/http-caching.md` |
| B01a `prompt-endpoints` | M1 | Deterministic classification JSON, immutable prompt, validated output, review outcome and distinct provider errors | `batteries/prompts.md` |
| B01b `stream-prompt-results` | B01a, M2 | Proxy progress before validated final output; disconnect frees inference slot and never retries visible output | `batteries/prompt-streaming.md` |
| B01c `live-prompt-provider` | B01b, provider decision | Approved outbound fields only, safe budgets and one qualified live provider; labeled eval measures quality/cost/latency | `batteries/prompt-provider.md` |
| B02a `durable-runs` | C03–C05, C08, storage decision | Start/read/cancel asynchronous routing without a write; atomic idempotency, outstanding limits, restart and stale-worker fencing | `batteries/runs.md` |
| B02b `run-event-recovery` | B02a, C06 | Bounded authorized events; disconnect preserves run; expired cursor recovery includes a same-boundary snapshot and watermark | `batteries/run-events.md` |
| B03a `agent-action-proposals` | B02b, approval decision | Typed queue proposal persists across restart; denied, expired and unauthorized approvals cannot invoke the write | `batteries/agent-proposals.md` |
| B03b `approved-agent-actions` | B03a | Atomically consume approval, record exact action/revision and enqueue. Kill and restart across that commit; verify exactly the reviewed revision may change. Exercise revocation, cancellation and ambiguous downstream commit | `batteries/approvals.md` |
| B04a `inbound-webhooks` | M1, storage and webhook decisions | Verified event creates one inbox record; crash/duplicate and rejection cases before acknowledgement | `batteries/webhook-ingestion.md` |
| B04b `outbound-webhooks` | B02b, webhook decision | Receiver returns `5xx`, then accepts retry with the same delivery ID. Redeliver without repeating the effect. Exercise egress restriction, retry exhaustion and authorized replay | `batteries/webhook-delivery.md` |
| B05 `mcp-tools` | C04, C06, MCP profile decision | Independent client calls read-only lookup; denied identity, Origin or tenant cannot read or assign | `batteries/mcp.md` |
| B06a `application-cache` | C04, C07, cache decision | Authorized queue catalog reuse, bounded storage and concurrent invalidation; verify freshness on the supported backend | `batteries/application-cache.md` |
| B06b `shared-limiter` | C05, limiter decision | Optional Redis profile: two replicas enforce the same atomic weekly quota and preserve use after tier changes and result-cache eviction; fail closed when the required quota backend is unavailable | `batteries/shared-limiter.md` |
| Core RC | M2 | Fresh packaged install and generated client; replay contracts and failures, diff schemas and rehearse pin upgrade/rollback on advertised targets | `releases/core-1.0.md` |
| Battery qualification | Each published battery's PR and supported core | Verify backend, recovery/deletion/restore or external interoperability/quality; document excluded profiles | `releases/batteries.md` |

M1 closes when C01–C05 and C08 pass the provider-free support API preview. M2 closes after M1 and C06–C07 pass with a non-model producer and public catalog. Preview gates apply to integrated profiles, not to preliminary work on independent branches.

Stable tags require maintainer sign-off against every shipped requirement ID, supported artifacts, provenance, compatibility and migration evidence, support window and excluded profiles. Block unresolved high/critical findings. Production claims are separate: verify the documented profile's measured load and recovery targets, including trap impact and persistent restore/reconciliation where applicable.

Battery sub-slices have separate PRs and acceptance tasks; qualification remains open until all required sub-slices pass. C07 follows C06 so its PR can exercise the actual stream's cache policy. Do not make C08 or core RC wait for a live AI provider. An unresolved M0 seam blocks the slices that need it; an unrelated failed probe does not block a passed seam. Skipped scenarios are never passes.

## Decision beads before dependent implementation

| Decision | Role | Acceptance |
| --- | --- | --- |
| Public operation declaration | design | Choose the minimum compatible route/schema seam and DTO shapes using M0. Pin an independent validator and external client generator; successful generation and client execution are C01 acceptance, not prerequisites to closing this decision. |
| Authenticated edge profile | design | Name the vetted verifier or gateway topology; show identity replacement and direct listener bypass rejection before claiming C04 support. |
| Live provider and eval policy | design | Name the provider, outbound field and retention policy, eval thresholds and credential path; keep live qualification open without approved credentials. |
| Persistent storage | design | Prove atomic acceptance and fencing on the selected backend; document retention, migration, deletion and restore. |
| Approval authority and write boundary | design | Specify roles, expiry and revocation, atomic revision check and reconciliation after ambiguous effects. |
| Webhook trust and delivery | design | Name verifier/signer, event schemas, egress policy, retry windows, terminal delivery outcomes and replay authorization. |
| MCP profile | explore | Name supported revision, independent client and auth profile; OAuth requires discovery and wrong-audience rejection evidence. |
| Catalog freshness | design | Document selected cache backend, bound, tenant scope and consistency during an overlapping fill. |
| Aggregate quota | design | Document atomic limiter backend, aggregate limit, supported topology and outage behavior. |

## Per-slice workflow

1. Draft an OpenSpec proposal, behavior scenarios and tasks with requirement IDs. Review the plan and address comments before implementation. After approval, create a Beads slice and one bead per OpenSpec task; include the runnable example, guide, and verification in task acceptance. Keep review and finding beads under the PR slice and link actual dependencies.
2. Use `bd ready`, claim the work and create an isolated worktree from the target branch. Use Slipway roles for planning, implementation and independent review. Do not hand unresolved design choices to an implementation role silently.
3. Implement the contract, example, guide and index links together. Before merge, replay the documented success and failure paths from a clean checkout of the reviewed head, verify guide output against fixtures, and check local links. In the PR body link the change, Beads ID, `SPEC.md` IDs, exact example/guide and executed evidence. Include runtime and rollback risks.
4. Record and resolve review findings and threads; re-review the exact latest head. Require the different-vendor review gate, passing required CI and a current branch before merge. If a gate cannot be reached, keep the PR open and create a blocker bead. Do not mark work merged or skip a gate based on an agent's claim.
5. Confirm merged SHA before closing code-changing beads. Archive the completed OpenSpec change with its agreed behavior. Verify docs and example links, and keep release and operational evidence separate from successful PR merges.

## M0 task graph for approval

| Task | Blocks | Role | Observable result |
| --- | --- | --- | --- |
| 1.1 Candidate pin and clean bootstrap | 2.1, 2.2 | implement | Candidate version verified; bad digest stops before execution |
| 2.1 Typed operation, schema and recoverable denial | 3.1 | implement | Happy path and negative request matrix recorded; any typed metadata gap named |
| 2.2 Real proxy stream and process lifecycle | 3.1 | implement | First event precedes completion; observed disconnect and trap behavior documented |
| 3.1 CI integration, evidence and links | M0 review and merge | implement | Indexed results, tested target matrix, benchmark environment/workload and explicit unsupported or untested capabilities |

Tasks 2.1 and 2.2 can run in parallel after 1.1. Use separate fixture ownership and one integration worktree for 3.1.
