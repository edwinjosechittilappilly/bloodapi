# Tasks

## 1. Native compatibility runner — `bloodapi-97n.29`

- [ ] 1.1 Port artifact preflight, frozen build, and fixture process ownership; prove clean registration replay, bad archive/lock refusal, and cleanup.
- [ ] 1.2 Port typed contract and admission cases, including native-control limitations and adapter successes.
- [ ] 1.3 Port nginx refusal, forwarding, SSE, and process-trap cases; preserve real sockets and wire assertions.
- [ ] 1.4 Port lifecycle and the exact input-boundary cases from PR #11; verify both platforms.
- [ ] 1.5 Pin the independent contract tools and verify a generated Blood consumer accepts the live 201 response and decodes the 422 problem without altering the contract.
- [ ] 1.6 Compare each incumbent and replacement outcome on both targets using identical archive digests. Document differences, block cutover for regressions, then remove old tooling and measure CI runtime against the recorded baseline (`bloodapi-97n.33`).

## 2. Native docs site — `bloodapi-97n.30`

- [ ] 2.1 Normalize landing content to plain Markdown and retain current anchors and links.
- [ ] 2.2 Build and validate all guide, source and example URLs with Blood under `/bloodapi/`; test missing page, asset and fragment separately.
- [ ] 2.3 Verify search, mobile, keyboard and nested navigation in the actual Blood-style site. Keep core docs usable without browser scripting.
- [ ] 2.4 Replace MkDocs and its Python hook, run both local preview and CI, independently review, then publish from `trunk` and verify the public URL.
