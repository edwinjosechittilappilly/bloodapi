# Tasks

Planning `bloodapi-97n.38`; feature `bloodapi-97n.18`. After plan approval create child Beads per task and review the single B05 PR. C04 and C06 must merge first.

## 1. B05 profile and host

- [ ] 1.1 Approve and document pinned `2026-07-28`, trusted-edge authentication topology, actual independently maintained client and exact version/source revision; if none exists, build a separately maintained protocol client and pin its revision. No interoperability claim before evidence.
- [ ] 1.2 Implement opt-in `server/discover`, tools/list and tools/call with pinned JSON-RPC complete results and required discovery/list caching hints, metadata and Origin validation; register only the read-only lookup and authorize its explicit tenant selector. Omit old sessions, GET stream and resumption.
- [ ] 1.3 Add runnable support-triage example and `docs/batteries/mcp.md` with client setup, discovery and lookup requests/responses, identical queue IDs in two tenants, malformed, denied Origin, identity, cross-tenant and assignment examples; document unsupported revisions and auth profiles.

## 2. Independent verification

- [ ] 2.1 Run the pinned independent client over real listener through the trusted edge: discover, list and call, assert pinned revision, tools-only capability, caching hints, complete result envelopes and input/output schema; prove the route allowlist forwards protocol version, method, applicable name and Origin without weakening identity stripping. Exercise valid traffic and malformed JSON-RPC, metadata mismatch, unsupported version, invalid Origin, forged identity, revoked and other-tenant denial using the same queue ID in two tenants, and assignment absence; prove handler non-invocation where applicable.
- [ ] 2.2 Verify legacy session/GET/resumption are not claimed, and request-scoped SSE cancellation if used; record client revision, exact server head and observed evidence. Coordinate index links with integration owner.
