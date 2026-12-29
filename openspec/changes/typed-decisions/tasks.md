# Tasks

## 1. C08 pure decisions

- [ ] 1.1 After C01/C02/C04 merge and authorization qualification, implement typed decision registration, immutable version and pure evaluator with stable reason codes and validated result, without a built-in provider.
- [ ] 1.2 Add synthetic support routing truth table for active entitlement, other applicable rule branches and unknown facts; test repeated identical evaluation, explicit abstention and unchanged ticket/queue state.
- [ ] 1.3 Bind the untrusted tenant selector to current issuer/subject/tenant grants before lookup and quota; verify identical ticket IDs in two tenants, invalid inputs, concealed cross-tenant/missing equivalence, zero evaluator calls on denial and invalid output redaction.
- [ ] 1.4 Inject deterministic typed judgment outcomes independently of B01 and prove uncertainty differs from failure, timeout, refusal and malformed judgment; no credentials or mutation.
- [ ] 1.5 Ship runnable support example and `docs/core/decisions.md` with explicit tenant selector, curl success, review, denial and failure, version and reason semantics; independently replay listener and generated OpenAPI/client contract against fixture and record evidence.
- [ ] 1.6 After C05 integration, independently exhaust the selected tenant's quota and assert `429`, `Retry-After` when known and zero evaluator and judgment calls; keep standalone C08 implementation independent of C05.
