# Proposal

## Why

BloodAPI's public repository has runnable examples and a deployed guide but no tagged releases. Developers need a fixed revision to reproduce an example and a short account of what changed before upgrading.

## What Changes

- Target one source preview per week when reviewed user-facing changes are ready. Cut the next version as soon as a verified security or correctness fix warrants it. Skip weeks without releasable changes.
- Maintain a root `CHANGELOG.md` with `Unreleased`, dated version sections, links to merged PRs, and upgrade or rollback notes where needed.
- Publish source-only GitHub prereleases from a reviewed `trunk` commit after pinned Linux and macOS qualification, a native docs build, and a clean-checkout quickstart round trip for that exact commit.
- Start with `v0.1.0-alpha.1`. Explain where to find tags, release notes, and the exact toolchain in the README and a short release guide.
- Check the official Blood changelog daily for candidate upgrades. Run upstream's package update and rewrite in an isolated checkout, then qualify the resulting candidate before proposing a change to the released pin.

## Capabilities

### New Capabilities

- `source-preview-releases`: versioned source snapshots, changelog and publication checks.
- `blood-upgrade-candidates`: daily upstream discovery, isolated migration, and promotion evidence.

### Modified Capabilities

None. This does not relax `SPEC.md` §7 or change API behavior.

## Impact

Release work affects GitHub Actions, published source tags, contributor instructions, and the docs project section. It does not publish a package registry artifact, an executable, or a production-supported deployment profile. Optional batteries remain unavailable unless their own released evidence says otherwise.
