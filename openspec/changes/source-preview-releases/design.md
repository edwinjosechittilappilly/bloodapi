# Design

## Context

The root package manifest has no publication version. The repository pins Blood and runs qualification on `ubuntu-24.04` and `macos-15`. The native docs workflow is separate from candidate replay. Reuse those checks so the release path stays current as the compiler or supported targets change.

## Goals / Non-Goals

**Goals:** Cut source previews after major features land, with a weekly review for smaller changes. Use one human-edited changelog and test the selected revision from a clean directory.

**Non-Goals:** No registry upload, binary distribution, automatic version guessing, stable latest release, or change to the current preview API.

## Decisions

- Use the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) layout: `Unreleased`, then the most recent version first, with Added, Changed, Fixed, Security and Known limitations as applicable. During a release PR move the relevant entries into `## [0.1.0-alpha.1] - YYYY-MM-DD`. Link the behavior-changing PRs and compare against the previous release tag once one exists. Link the root `CHANGELOG.md` from README and CONTRIBUTING. Put release steps in `docs/releases/preview.md` and index them under Project, off the quickstart.
- Start preparing a cut after a major feature merges or a verified urgent fix is ready. Review smaller changes weekly. A maintainer merges the changelog update, then qualifies the exact `trunk` revision before protected publication. Do not allow the calendar to publish pending code or create empty versions. `v0.1.0-alpha.N` is a Git tag family for this initial channel; it is not Blood's version or a registry version.
- Verify a trusted maintainer release record keyed to both the tag and full merged `trunk` SHA before granting write access. Store the record outside the source commit so it can name that commit: include requirement-ID evidence, migration and security dispositions, upstream pin, and excluded profiles. Check that the candidate is the next version and has a finalized dated changelog section. Reuse the pinned Linux/macOS candidate and docs workflows. A version-aware quickstart must resolve BloodAPI to the selected SHA in its own locked workspace, rather than silently reuse the existing Hello Ticket dependency revision. Assert the resolved commit and documented JSON and status in a clean consumer before and after publication. Release runs cannot skip runtime checks; verification does not deploy Pages. Use Blood and POSIX shell for new tooling.
- Keep verification read-only; give `contents: write` only to the publication job. Serialize the version check and publication. Require an active rule preventing tag updates and deletion without a publisher bypass. Create the exact tag using GitHub's atomic [create reference API](https://docs.github.com/en/rest/git/refs#create-a-reference), which does not replace existing refs; then publish with `gh release create --verify-tag --prerelease --latest=false`. A timeout is ambiguous: read the tag and release before retrying. A matching existing prerelease is read-only; a matching tag without a release can complete after revalidation. Refuse any conflict. Link evidence in the notes and verify the final published tag; fix released code with a new version.
- For the first cut, describe typed HTTP plus OpenAPI, validation and Problem Details, standalone Hello Ticket, and the public docs. Note any merged lifecycle or issuer work as qualification evidence, not a supported security profile. To roll back, check out or lock the prior known-good tag with its documented Blood pin; for the first cut, explicitly say no earlier published preview exists.

## Daily upstream candidate lane

Use the [Blood changelog](https://blood-lang.org/changelog) to explain what changed. Discover published GitHub tags and the target release assets from [`anomalyco/blood`](https://github.com/anomalyco/blood/releases); the HTML changelog is evidence, not a version parser. Detect once a day and also allow a manual run. If the exact published candidate and the active BloodAPI pin have already been evaluated against the same source revision, report the previous evidence without repeating the work.

Use a detached, clean candidate checkout with isolated compiler caches and the target Blood executable verified against its upstream release digest. Clear inherited settings that direct the target compiler to an older standard library or package store. Run `BLOOD_TOOLCHAIN=local`, `blood pkg update`, and a dry `blood rewrite --to <candidate> --from <active>`. Apply only in that candidate checkout. If the package command changed the tracked lockfile, either record the reviewed lockfile separately or allow the dirty checkout only after verifying the changes are confined to that known lockfile. Capture the rewrite diff and inspect the upstream upgrade guide for changes the rewrite cannot cover, including manifest caps, enum cases, and silent pattern changes.

Qualify the candidate with its own locked dependency graph, current Linux/macOS and docs checks, exact wire comparison, and a clean standalone package replay. Keep failing candidates out of `trunk`. A passing candidate can become a reviewed pin-bump PR naming the old and new versions, digests, observed API and wire deltas, and rollback. Scheduled discovery and qualification never change a release tag, rewrite the main checkout, or publish.

## Risks / Trade-offs

Manual dispatch is a deliberate release decision; CI completion alone does not publish. A platform or toolchain failure blocks the cut. An early prerelease may contain breaking changes, so call those out and show how to move back to a prior tag. Stable support still requires the separate release decision in `SPEC.md` §7.
