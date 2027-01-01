# Tasks

## 1. Changelog and release guide

- [ ] 1.1 Add root `CHANGELOG.md` with `Unreleased` and the first dated preview section. Link merged PRs for actual supported behavior, document the Blood pin and preview limits, and identify the first cut as having no previous published version.
- [ ] 1.2 Document release cuts after major features, the weekly review and urgent-fix path, clean-checkout instructions, how to upgrade or return to the previous tag, and how to handle a failed or already published cut. Link the changelog and Releases from README and CONTRIBUTING. Link the guide from the native docs Project section and verify it on Pages.

## 2. Exact-commit preview workflow

- [ ] 2.1 Validate trunk, the next preview version, a unique dated section with finalized merged-PR-backed notes, and a maintainer record for the exact merged SHA with all SPEC §7 evidence fields. Reject invalid, out-of-order, skipped, empty, duplicate and placeholder-only versions, non-trunk input, and evidence for an unmerged or other SHA without creating a tag.
- [ ] 2.2 Reuse pinned Linux/macOS replay and native docs checks in a read-only release path. A clean frozen quickstart must resolve BloodAPI to the exact candidate SHA and assert `201` and `422` plus their documented fields. Confirm release runs cannot take a docs-only or failed-check bypass.
- [ ] 2.3 Add serialized, separately permissioned publication with a protected immutable ref and atomic create-if-absent. In a disposable repository prove both GitHub artifacts match the verified SHA, conflicting refs cannot publish, same-release retries are read-only, ambiguous writes are reconciled before retry, and invalid inputs create neither ref nor release.

## 3. Daily upstream candidate lane

- [ ] 3.1 Add daily and manual read-only upstream discovery with reports for no newer version, new published candidate, source unavailable, and an already evaluated candidate. Record the official release, changelog entry, commit and artifact digests.
- [ ] 3.2 Add an isolated migration replay using the verified target compiler and separate caches. Run package update, dry rewrite, and apply; verify that lockfile-only dirt is handled deliberately and unrelated dirty state fails. Exercise the actual 0.0.25 to 0.0.26 migration and document required manual changes.
- [ ] 3.3 Run exact candidate-versus-pin contract and wire checks, both current platforms, docs, and untouched old-pin rollback. Show failed qualification leaves the release pin unchanged. Record results and require a separate reviewed promotion PR.

## 4. First public preview

- [ ] 4.1 Independently review the release workflow and source snapshot, record the pin and exclusions, and merge the readiness PR. Dispatch read-only qualification of the reviewed trunk commit for `v0.1.0-alpha.1`. Publication may proceed only after its required jobs and approved release record pass for that SHA.
- [ ] 4.2 Verify the public prerelease page, published tag-to-commit link, changelog and notes, and the exact tagged dependency resolution and wire output in a clean frozen consumer. Record evidence and close the release Beads. No stable or production support claims.
