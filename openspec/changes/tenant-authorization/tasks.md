# Tasks

Tracked in Beads: `bloodapi-97n.7`. Tasks 1.1–1.3 map to `.7.1`–`.7.3`; tasks 2.1–2.2 map to `.7.4`–`.7.5`. Close code-changing Beads after their PR merges with acceptance evidence.

## 1. Profile and policy

- [ ] 1.1 Select and pin a vetted bearer verifier and issuer fixture; prove the nginx/private Unix trust boundary, timeout, expiry, issuer renewal, refresh-token rejection, rotation and revocation with real credentials. Keep the supported-profile gate open if verification or isolation is not qualified.
- [ ] 1.2 Add explicit public/protected route inventory, principal extraction at the configured boundary, and fail-closed Problem Details. Test forged and duplicate assertions, missing/invalid/expired credentials, and verifier failure without handler entry.
- [ ] 1.3 Add current role/permission resolution and scoped ticket reads, writes, and list queries. Check authorized access, revoked grants, backing service failure, same cross-tenant/absent response, no cross-tenant writes, and scope-stable pagination.

## 2. Runnable delivery

- [ ] 2.1 Add the protected help-desk example with exact commands, sample requests and expected outputs; link it from its guide, example index, and docs site.
- [ ] 2.2 Run pinned platform replays, real gateway/issuer checks, strict docs, and independent exact-head review; apply findings, merge and close Beads with evidence.
