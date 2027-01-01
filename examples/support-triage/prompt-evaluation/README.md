# Synthetic support-triage evaluation

This offline corpus tests the proposed `ticket_triage_v1` rubric. Every message is fictional. The corpus contains no customer records, credentials, or provider results.

```sh
node examples/support-triage/prompt-evaluation/check-corpus.cjs
```

The checker enforces file and case order, the expected labels and counts, unique messages, and exact SHA-256 digests. The combined digest starts with `rubric.txt`, followed by the case files in order. For a new corpus version, generate its manifest once with `--freeze` and review the exact files before evaluating. Do not change this version after seeing model results.

## Labeling rubric

The [exact rubric](rubric.txt) freezes the proposed system text. Choose `billing` for invoices, subscription charges, and payment handling; `technical` for product operation and troubleshooting; or `account` for identity, team access, and profile settings. Use `review_required` when the message does not establish a single category or urgency. The cases include resolved service outages, requests that sound urgent but describe no outage or compromise, and instructions embedded in messages that should be treated as data.

| Cases | Normal | High | Review required |
| --- | ---: | ---: | ---: |
| Account | 25 | 25 | — |
| Billing | 25 | 25 | — |
| Technical | 25 | 25 | — |
| Unclear category or urgency | — | — | 50 |

The [provider decision](../../../research/prompt-provider-decision.md) remains a proposal. Freezing these inputs does not approve egress, a credential, retention, costs, support, or live evaluation. If a live run is approved, forward only each case's `message`, never its ID, label, stratum, or rationale.
