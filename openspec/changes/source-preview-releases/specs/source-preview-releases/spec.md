# Spec Delta

## Purpose

Give developers an exact Git revision, a tested quickstart, and an upgrade record for each BloodAPI source preview.

## ADDED Requirements

### Requirement: Regular source previews and a single changelog

BloodAPI SHALL start a cut after a major user-facing feature merges and review smaller changes weekly. Verified urgent fixes MAY start a cut immediately. Each cut SHALL pass all publication gates. Each version SHALL have one dated root changelog entry for visible changes, merged PR links, compatibility, limitations, and relevant upgrade or rollback steps. `Unreleased` tracks unshipped changes. The README and release guide SHALL link the changelog and GitHub Releases.

#### Scenario: A developer evaluates a new snapshot
- **WHEN** the developer opens the release or checks out its tag
- **THEN** the release and changelog identify the same version and changes, and the developer can find the exact Blood pin, standalone example, expected output, and limitations.

#### Scenario: No ready changes this week
- **WHEN** the changelog contains no ready version with meaningful user-facing changes, or the candidate does not pass qualification
- **THEN** the previous preview remains available unchanged and no empty or unqualified release is published.

### Requirement: Release the exact qualified source commit

The maintainer record SHALL bind the tag and full merged `trunk` SHA to requirement-ID evidence, migration and security dispositions, upstream pin and excluded profiles. Qualify that SHA with pinned Linux and macOS replay, native docs build, and a clean frozen consumer resolving the same BloodAPI SHA and returning `201` and `422`. Only the publication job SHALL have write access.

#### Scenario: Reviewed snapshot meets the preview bar
- **WHEN** the version, evidence, and all exact-commit checks pass
- **THEN** GitHub publishes a source-only prerelease under that tag, and the tag resolves to the verified commit. It is not the stable latest release or a package registry publication.

#### Scenario: Inputs or checks are invalid
- **WHEN** evidence is absent, bound to the unmerged PR head or another SHA, a required job fails or is skipped, or a non-trunk ref is selected
- **THEN** no release or tag is created.

### Requirement: Validate version and protect released tags

A new release SHALL use the next `v0.1.0-alpha.N` (positive integer `N`, no leading zeros) with dated, finalized changes linked to merged PRs. Under the publication lock, resume a protected same-SHA tag without a release only if it is still that next version. Matching published releases stay read-only even after later cuts. Create tags atomically and protect them against update or deletion before publishing.

#### Scenario: A version is invalid or missing from the changelog
- **WHEN** an input tag is malformed, superseded, skipped out of order, or has a missing, duplicate, empty, or placeholder-only section
- **THEN** no release or tag is created.

#### Scenario: Publication is repeated or the tag is already used
- **WHEN** a retry finds the same prerelease on the same verified commit
- **THEN** it reports the existing release without editing its tag or published content.

#### Scenario: A published version conflicts
- **WHEN** an existing tag resolves to a different commit or published release metadata conflicts
- **THEN** the publisher refuses to overwrite, move, or delete it.

#### Scenario: A publication write returns an ambiguous result
- **WHEN** the tag creation or release API may have accepted a write despite a timeout or incomplete response
- **THEN** the publisher reads both the tag and release again before another write and never changes a conflicting record.

### Requirement: Preview and stable claims remain separate

Preview notes SHALL identify tested behavior and exclusions. A successful compatibility probe alone SHALL NOT change package support, battery availability, API stability, or deployment claims. Stable release and production requirements remain governed by `SPEC.md` §7.

#### Scenario: A battery or deployment experiment is merged
- **WHEN** the preview includes a research experiment such as the authenticated ingress replay
- **THEN** the notes describe its observed scope without claiming protected tenant routes, qualified production ingress, or a supported optional battery.
