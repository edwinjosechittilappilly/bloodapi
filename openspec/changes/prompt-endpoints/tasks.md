# Tasks

## 1. B01a deterministic prompt endpoint

- [ ] 1.1 After M1 merges, implement opt-in typed registration, immutable template/schema revision identity and server-selected model, deadline and input/output budgets; reject conflicting revisions and caller overrides.
- [ ] 1.2 Enforce auth, tenant/resource scope and quota before invocation; project only approved `message` into the provider request, fail on missing fields and prove secrets, notes and identity headers are absent from captured egress and default logs.
- [ ] 1.3 Implement deterministic fake and strict final validation; independently test classified, real abstention, refusal, malformed/invalid JSON and enums, timeout, budget and unavailable failures, including missing versus zero usage and no invented answer.
- [ ] 1.4 Deliver executable synthetic support classification fixture and `docs/batteries/prompts.md`; independently replay request, success, review, failure, denied resource and generated OpenAPI/client contracts without credentials.

## 2. B01b streaming prompt results

- [ ] 2.1 After B01a and M2/C06 merge, integrate bounded ephemeral streams with explicit partial, validated final and typed terminal error events; pre-header failures use HTTP errors and EOF without final is incomplete.
- [ ] 2.2 Add proxy-backed independent tests for visible progress, slow readers, malformed final, abrupt disconnect, deadline and slot release; count provider calls and prove no retry after visible output, including cross-provider.
- [ ] 2.3 Deliver runnable SSE support example and `docs/batteries/prompt-streaming.md`, including partial-versus-final semantics and cancellation/failure outputs.

## 3. B01c one live provider qualification

- [ ] 3.1 After B01b, obtain and record the separate approved selection of exactly one provider/model, credential path, TLS egress, exact field allowlist, retention/deletion policy, versioned labeled corpus and numeric quality/cost/latency thresholds before implementation or evaluation; otherwise keep this slice blocked.
- [ ] 3.2 Implement that provider adapter under the approved policy, prove actual egress field projection and hard enforceable budget/deadline behavior, and document `docs/batteries/prompt-provider.md` including exclusions and usage limitations.
- [ ] 3.3 Independently run the real-provider corpus using authorized credentials; record actual dataset and prompt versions, sample count, model, run date, failures, quality, measured cost and latency against pre-approved thresholds. Treat missing credentials, unmeasurable metrics, skips and failures as unqualified; do not block core or substitute fake evidence.
