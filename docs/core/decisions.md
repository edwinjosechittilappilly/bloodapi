# Protected ticket routing decisions

Version `1` is a pure, deterministic recommendation. It does not change a ticket or queue and needs no provider. The application must retain the version's implementation and facts to reproduce an old decision. Stable reasons are `active_billing_entitlement`, `inactive_billing_entitlement`, `insufficient_entitlement_evidence`, `technical_category`, `insufficient_category_evidence`, and `conflicting_category_evidence`. A review result is an abstention, not a negative routing decision.

The protected operation is `POST /decisions/ticket-routing/evaluate`. `X-Tenant-ID` is an **untrusted selector**, not a grant. A qualified ingress authenticates the caller, overwrites the identity assertion, and allows this selector through separately. The private listener must not be exposed directly to untrusted peers. Current issuer/subject/tenant grants are checked under the repository lock before selecting scoped facts; those facts are copied out before judgment and evaluation. The JSON body accepts only `ticket_id`; clients cannot supply category or entitlement.

For a qualified gateway at `$BASE` with a bearer credential `$TOKEN` granted to `acme`:

```sh
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}'
# route to billing, reason active_billing_entitlement, decision_version 1
curl -sS "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: acme' -H 'Content-Type: application/json' -d '{"ticket_id":"t-18"}'
# review_required, reason insufficient_category_evidence, decision_version 1
curl -sS -i "$BASE/decisions/ticket-routing/evaluate" -H "Authorization: Bearer $TOKEN" -H 'X-Tenant-ID: other' -H 'Content-Type: application/json' -d '{"ticket_id":"t-17"}'
# 404, indistinguishable from an absent ticket in acme
```

An injected judgment is a typed boundary, not part of the evaluator. The route invokes it only when the category is unknown; known categories do not depend on judgment availability. Uncertain judgment produces review. Failures produce Problem Details instead: `judgment-timeout` (504), `judgment-unavailable` (503), `judgment-refused` (502), and `judgment-invalid-output` (502), each prefixed by `urn:bloodapi:problem:`. No decision is returned on these failures. The fixture's `unavailable` mode demonstrates the 503 without a provider. Input validation and output redaction use the core checked HTTP contract.

The standalone wire schema requires an object with a string `ticket_id`. The response requires string `outcome`, an array of string `reasons`, and nonempty string `decision_version`; `queue` is an optional nonempty string omitted for review. The dispatcher validates the registered input and output schemas, and the separate Blood consumer uses its own response and failure DTOs. The public OpenAPI generator does not publish protected operations; this fixture does not change that policy.

## Run the private replay

Install the [pinned Blood compiler](../releases/preview.md#inspect-a-candidate-without-changing-it) and run this from the repository root:

```sh
BLOOD=blood sh examples/support-triage/typed-decisions/replay.sh
```

The replay starts a private Unix listener and uses a separate Blood program to observe the replies. It checks a known category, review for an unknown category, concealed denials, invalid input, and the four judgment failures. It uses local fixtures and no external service. The consumer supplies the private identity assertion on the test socket; do not expose that socket to untrusted peers. This replay does not qualify an authentication gateway or exercise quota integration.
