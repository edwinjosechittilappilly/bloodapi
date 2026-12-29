# Tasks

## 1. C08 pure decisions

- [ ] 1.1 After C01/C02/C04 merge and authorization qualification, implement typed decision registration, immutable version and pure evaluator with stable reason codes and validated result, without a built-in provider.
- [ ] 1.2 Add synthetic support routing truth table for active entitlement, other applicable rule branches and unknown facts; test repeated identical evaluation, explicit abstention and unchanged ticket/queue state.
- [ ] 1.3 Integrate protected resource authorization and trusted fact lookup; verify invalid inputs, cross-tenant/missing equivalence and no evaluator invocation on denial; exercise invalid output redaction.
- [ ] 1.4 Inject deterministic typed judgment outcomes independently of B01 and prove uncertainty differs from failure, timeout, refusal and malformed judgment; no credentials or mutation.
- [ ] 1.5 Ship runnable support example and `docs/core/decisions.md` with curl success, review, denial and failure, version and reason semantics; independently replay listener and generated OpenAPI/client contract against fixture and record evidence.
