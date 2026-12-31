# Tasks

## 1. B01a deterministic prompt endpoint

- [x] 1.1 After M1 merges, implement opt-in typed registration and approved persistent cross-release revision-to-template/schema digest manifest; reject altered sole artifacts under a previously approved name and caller model, deadline or budget overrides.
- [x] 1.2 Allowlist `X-Tenant-ID` as an untrusted selector at the C04 edge. Exercise same-ID tickets in two tenants through it and prove denial occurs before lookup, quota debit or inference. Project only approved `message` and verify that secrets, notes and identity headers are absent from egress and default logs.
- [x] 1.3 Implement deterministic fake and strict final validation; trigger malformed output only with approved synthetic message content, not excluded ticket ID; independently test classified, real abstention, refusal, malformed/invalid JSON and enums, timeout, budget and unavailable failures, including missing versus zero usage and no invented answer.
- [x] 1.4 Deliver executable synthetic support classification fixture and `docs/batteries/prompts.md`; independently replay request, success, review, failure, denied resource and generated OpenAPI/client contracts without credentials.

JSON evidence: [PR #90](https://github.com/edwinjosechittilappilly/bloodapi/pull/90) merged the private fixture and its native replay.

## 2. B01b streaming prompt results

- [x] 2.1 After B01a and M2/C06 merge, integrate bounded ephemeral streams with the same tenant/resource authorization, quota, egress projection and budgets as JSON before inference; require explicit operator approval of visible deltas, emit validated final and typed terminal error events; pre-header failures use HTTP errors and EOF without final is incomplete.
- [x] 2.2 Independently replay selector forwarding, same-ID tenant isolation, auth and quota denial, exhausted budget and zero inference through the proxy. Check approved-field egress without secret canaries, visible progress, slow readers, malformed final, abrupt disconnect, deadline and slot release. Count provider calls to rule out retry after visible output, including cross-provider.
- [x] 2.3 Deliver runnable SSE support example and `docs/batteries/prompt-streaming.md`, including explicit operator delta approval, partial-versus-final semantics and cancellation/failure outputs.

Streaming evidence: [Ubuntu issuer and proxy run 53019646455](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/53019646455) at `a23b4b1552bb87af6b94b2a192ede0ad2af88d8f` observed peer cancellation, distinct idle and absolute deadlines, and a downstream nginx write timeout for the paused client. That timeout is a proxy observation; the native writer's separate timeout was verified in C06.

## 3. B01c one live provider qualification

- [ ] 3.1 After B01b, obtain and record the separate approved selection of exactly one provider/model, credential path, TLS egress, exact field allowlist, retention/deletion policy, versioned labeled corpus and numeric quality/cost/latency thresholds before implementation or evaluation; otherwise keep this slice blocked.
- [ ] 3.2 Implement that provider adapter under the approved policy, prove actual egress field projection and hard enforceable budget/deadline behavior, and document `docs/batteries/prompt-provider.md` including exclusions and usage limitations. Prove a standalone consumer grants network and credential capabilities only to the live adapter; core and fake runs work without them.
- [ ] 3.3 Independently run the real-provider JSON corpus using authorized credentials; record dataset and prompt versions, sample count, model, date, per-case outcomes and quality/cost/latency against pre-approved thresholds. Include expected review, unexpected abstention and provider failure in all-case denominators; state conditional denominators and separate actual usage from missing usage. Missing credentials, required unmeasurable metrics, skips and failures remain unqualified; no fake evidence substitutes.
- [ ] 3.4 Independently qualify live SSE through the reference proxy: observe real partials, validate final success, and disconnect mid-inference while observing upstream cancellation and slot release. Withhold all live SSE support claims if any evidence is missing or fails.
