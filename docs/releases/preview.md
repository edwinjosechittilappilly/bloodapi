# Source preview releases

BloodAPI source previews are snapshots for evaluation, not a package registry, binary distribution, stable API, or production support. The proposed initial tag family is `v0.1.0-alpha.N`, where `N` is a positive integer without leading zeros. This is a BloodAPI tag, not the Blood compiler version. The first candidate is `v0.1.0-alpha.1`; naming it here does **not** mean that it has been tagged or published.

You can qualify the current `trunk` commit with the read-only workflow below. Protected publication is still a proposed process. Do not create a tag or release manually to bypass it. Follow the [changelog](../../CHANGELOG.md) and [GitHub Releases](https://github.com/edwinjosechittilappilly/bloodapi/releases) for actual release information. See [Core 1.0 release status](core-1.0.md) for the separate stable and production gates.

## Choose a cut

Start a cut when a major user-facing feature merges: a new API capability, a substantial change to how users install or run BloodAPI, or a change they need to plan an upgrade around. A maintainer also reviews `Unreleased` weekly for smaller changes worth releasing. An urgent verified fix can use the same process immediately. Publish only when meaningful changes are ready and the exact candidate qualifies. If nothing is ready or a required check fails, leave the previous preview unchanged.

1. Prepare a release PR with one dated section for the next version, moving only ready changes out of `Unreleased`. Link relevant merged behavior-changing PRs; describe breaking changes, the Blood pin, tested scope, exclusions and upgrade or rollback steps. Compare against the prior release when one exists. Obtain independent review and merge to `trunk`.
2. Select the full **merged trunk commit**, not the PR head. A trusted maintainer records evidence outside that commit, keyed to both its full SHA and the proposed tag: requirement IDs and evidence, migration and security dispositions, upstream Blood pin, and excluded profiles. Record any unresolved issue and do not claim unsupported batteries or deployment profiles. Evidence for another commit, an unmerged PR head, or a non-trunk ref is not evidence for this cut.
3. Qualify that exact SHA with the pinned Linux and macOS candidate replays, native docs build, and a clean frozen standalone consumer. The consumer must resolve BloodAPI to that SHA and assert both documented `201` and `422` responses and fields. Required failed, skipped, stale, expired, missing, or SHA-mismatched evidence blocks the cut; refresh it and repeat the affected qualification against the selected SHA. A docs-only PR shortcut is not a release qualification. A new merge or changed candidate requires a new record and checks for the new SHA.
4. Publication remains unavailable until there is a reviewed protected publisher. The proposed process rechecks the next version, evidence, and immutable-tag protection under a publication lock. Only a separate publication job may have `contents: write`. It creates the tag atomically without replacing an existing ref, then creates a GitHub **prerelease**, not stable latest, with a link to the evidence.
5. Verify the public release and tag both identify the qualified commit, and repeat the clean frozen consumer check against the published tag. The release notes and changelog must agree. If verification fails, treat the cut as failed and communicate the limitation; do not silently rewrite the tag or release. A correction requires a new reviewed cut.

## Qualify the exact commit

From a checkout with the reviewed `trunk` commit and GitHub CLI access to the canonical repository, submit the reviewed full SHA:

```sh
gh workflow run preview-consumer.yml --ref trunk -f candidate_sha="$reviewed_sha"
```

`reviewed_sha` is the full merged SHA recorded in step 2. The [qualification workflow](../../.github/workflows/preview-consumer.yml) checks that it is still current, replays the pinned Linux and macOS environments, builds native docs, and runs the frozen standalone consumer on both platforms. Require the **Qualify exact source preview** job to succeed and retain the run link with the cut evidence. If `trunk` advances during the run, select and review the new candidate instead of using the stale result.

This workflow neither publishes a release nor deploys Pages. The separate [docs workflow](../../.github/workflows/docs.yml) only deploys on a `trunk` push.

### Verify the recorded attempt

Keep the run ID and attempt number from the Actions page. With GitHub CLI and a `jq` build that preserves exact decimal numbers, inspect the recorded result with the same reviewed SHA:

```sh
sh tools/verify-preview-receipt.sh "$reviewed_sha" "$run_id" "$run_attempt"
```

The command returns a JSON receipt only if that exact attempt ran from the canonical `trunk` and every required job succeeded. It verifies historical evidence; it does not say the commit is still current or authorize publication.

## Inspect a candidate without changing it

From the repository root, these commands only inspect the checkout and the selected platform's compiler pin:

```sh
git status --short
git rev-parse HEAD
git log -1 --format='%H %s'
git tag --list 'v0.1.0-alpha.*'
sh tools/blood-candidate.sh tag
sh tools/blood-candidate.sh name
```

Local tags may be incomplete; inspect [GitHub Releases](https://github.com/edwinjosechittilappilly/bloodapi/releases) and the remote refs before making a version decision. To verify a downloaded official archive without extracting or modifying it, use its actual absolute path:

```sh
sh tools/blood-candidate.sh verify /absolute/path/to/blood-0.0.30-macos-arm64.tar.gz
```

The filename above is the macOS arm64 asset; on Linux x86-64 use the name printed by `sh tools/blood-candidate.sh name` and the corresponding archive. The script rejects unsupported hosts and checks the host-specific pinned SHA-256. The current pin is Blood `v0.0.30`; obtain the matching complete archive from the [official Blood release](https://github.com/anomalyco/blood/releases/tag/v0.0.30), verify it before extraction, and use its `blood` executable with its accompanying store. `blood --version` reports the compiler actually on your path; it is not by itself archive verification. The [compatibility evidence](../compatibility/blood-toolchain.md) records historical observations and their platform scope.

## Use a preview or return to a known-good revision

After a release actually exists, inspect its GitHub release notes, tag-to-commit mapping, Blood pin, changes and limitations. In a fresh clone, check out the released tag in detached mode and confirm `git rev-parse HEAD` equals the full commit in the release evidence. Use the documented compiler archive for that release, not whichever compiler happens to be installed. Keep the original checkout and its compiler/cache available until the new revision has passed your consumer checks.

The repository's [Hello Ticket guide](../../examples/hello-ticket/README.md) shows the currently runnable standalone consumer and its `201` receipt and `422` validation error. Its [`package.blood`](../../examples/hello-ticket/package.blood) and [`package.lock`](../../examples/hello-ticket/package.lock) pin BloodAPI to a specific Git commit. Checking out a different BloodAPI tag does **not** change that dependency. For release qualification, create a separate clean consumer from the example, set its BloodAPI Git revision to the full candidate commit, regenerate and review its lock using the pinned compiler, then confirm the `bloodapi` lock entry's `commit` is exactly that SHA. Fetch its dependencies, run frozen, and check the status and response fields described in the example. Repeat from a clean consumer after publication against the tag's resolved SHA. The existing example lock alone is not proof of the candidate.

For rollback after a later preview, choose the last known-good released tag and its recorded Blood pin; return both the application dependency revision and its lock to that release's full commit, and use the matching verified compiler and separate caches. Blood 0.0.30 does not automatically select older checkout pins. When returning to a trusted 0.0.29 checkout, run the verified 0.0.29 executable with `BLOOD_TOOLCHAIN=local` and its own bundled store. Run the frozen consumer and your own compatibility checks again. Preserve the newer checkout and evidence for diagnosis; do not move or delete a published tag. If your application has persistent data, review its migration and restore requirements before reverting; a source rollback does not automatically reverse data changes.

For the **first** preview there is no earlier published preview tag to return to. Before testing, retain a known-good source commit, its dependency lock, and its verified Blood pin; return to those if the candidate fails. Do not invent a prior release.

## Failed cuts, retries, and conflicts

- **Failure before publication:** leave any existing release unchanged, fix the problem, and requalify a reviewed merged commit with fresh evidence. Never publish by skipping a failed or missing required job.
- **Already published:** if the existing prerelease, tag and verified SHA all match, report the existing release read-only. Do not edit its notes or tag on a retry, including after a later cut.
- **Tag exists, release absent:** resume only if the protected tag points to the same verified SHA, the version is still next, and all evidence and checks remain valid under the publication lock. Otherwise stop and resolve the issue through review.
- **Conflict:** if a tag points to a different commit, release metadata conflicts, tag protection is absent, or the version is no longer next, stop. Never force, overwrite, move or delete a tag or release to make a cut pass.
- **Ambiguous write or timeout:** read both the tag and release before any retry. A matching completed release is read-only; a matching tag without a release follows the revalidation rule above; any conflict stops publication. Do not assume a timeout means the write failed.

These rules describe the intended automation and operator decisions; they do not make an unpublished tag available or authorize a manual bypass.
