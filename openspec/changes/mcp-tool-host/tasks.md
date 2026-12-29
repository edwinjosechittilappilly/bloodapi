# Tasks

Planning `bloodapi-97n.38`; feature `bloodapi-97n.18`. After plan approval create child Beads per task and review the single B05 PR. C04 and C06 must merge first.

## 1. B05 profile and host

- [ ] 1.1 Approve and document pinned `2026-07-28`, trusted-edge authentication topology, actual independently maintained client and exact version/source revision; if none exists, build a separately maintained protocol client and pin its revision. No interoperability claim before evidence.
- [ ] 1.2 Implement opt-in single-endpoint JSON-RPC and required metadata/Origin validation for the pinned revision; omit old sessions, GET stream and resumption. Register only the typed read-only queue lookup using current C04 authorization.
- [ ] 1.3 Add runnable support-triage example and `docs/batteries/mcp.md` with client setup, complete request/response and malformed, denied Origin, identity, cross-tenant and assignment examples; document unsupported revisions and auth profiles.

## 2. Independent verification

- [ ] 2.1 Run the pinned independent client over real listener and trusted edge: list, call, input/output validation and actual response, then malformed JSON-RPC, metadata mismatch, unsupported version, Origin, revoked and other-tenant denial and assignment absence; prove handler non-invocation where applicable.
- [ ] 2.2 Verify legacy session/GET/resumption are not claimed, and request-scoped SSE cancellation if used; record client revision, exact server head and observed evidence. Coordinate index links with integration owner.
