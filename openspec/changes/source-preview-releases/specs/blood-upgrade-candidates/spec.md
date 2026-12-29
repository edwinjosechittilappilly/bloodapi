# Spec Delta

## Purpose

Find upstream Blood changes early without changing the compiler or dependencies used by released BloodAPI versions.

## ADDED Requirements

### Requirement: Discover published Blood candidates daily

BloodAPI SHALL check for newer published releases from `anomalyco/blood` daily and on request. The check SHALL link the official changelog and record the release commit and target artifact digests. Discovery SHALL NOT change source, locks, tags, or published releases.

#### Scenario: There is no new candidate or matching evidence already exists
- **WHEN** the check finds no newer version or finds evidence for the same artifact digests, active pin and BloodAPI source commit
- **THEN** it reports what it found without opening duplicate work or running another migration.

#### Scenario: Release data or target assets cannot be confirmed
- **WHEN** the upstream source is unavailable, a required asset is missing, or a digest disagrees with the release record
- **THEN** it reports an unverified candidate and leaves the released pin unchanged.

### Requirement: Replay package update and rewrite in an isolated candidate checkout

Use a verified target Blood executable and separate compiler, package and standard-library stores. The lane SHALL start with a clean candidate checkout, run `blood pkg update`, save the dry rewrite output, and apply the same version pair only to that checkout. It SHALL reject unrelated dirty files and keep manual migration notes with the candidate diff.

#### Scenario: Blood 0.0.25 to 0.0.26 changes the lockfile first
- **WHEN** the 0.0.26 compiler updates the existing package lock and the rewrite notices that modification
- **THEN** the candidate record shows the lock-only change before any `--allow-dirty` apply, and the active 0.0.25 checkout stays untouched.

### Requirement: Require a reviewed pin change after candidate qualification

A pin-bump PR SHALL show Linux and macOS, frozen consumer, OpenAPI and representative wire, lifecycle and native docs evidence using the candidate lock. Record the old and new source revision, artifact digests, expected behavior changes and rollback to the previous pin. Promotion requires independent review and green tests; the scheduled lane cannot merge or publish it.

#### Scenario: Rewrite succeeds but the candidate does not qualify
- **WHEN** manual changes are outstanding, a check fails, or a contract/wire difference lacks a reviewed explanation
- **THEN** report the blocker and retain the current published pin. Keep old and new caches separate when proving rollback.
