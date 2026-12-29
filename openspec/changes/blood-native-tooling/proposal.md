# Proposal

## Why

The framework and examples should show developers how to use Blood without requiring a second language runtime. BloodAPI’s application code is already Blood, but the compatibility runner, generated-client check, and docs build currently require Python.

## What Changes

- Port compatibility orchestration and socket assertions to Blood. Preserve the pinned archive checks and evidence for typed HTTP, admission, ingress, lifecycle, and streaming.
- Replace the existing Python-based interoperability checks with an independently generated Blood consumer and schema validation that do not depend on the framework implementation being tested.
- Build the Blood-style documentation site from canonical Markdown with Blood. Preserve readable navigation, example pages, search, and offline assets; publish from the public default branch after the site qualifies.
- Document bootstrap commands for humans. Remove the replaced Python files, dependency locks, examples, and CI steps after their Blood replacements pass the same acceptance gates.

## Capabilities

### New Capabilities

- `blood-native-tooling`: reproducible compatibility and documentation builds without the Python runtime.

### Modified Capabilities

None. This change does not change the public HTTP contract or claim previously unqualified platform behavior.

## Impact

Examples, compatibility fixtures, the documentation builder, and CI. Keep Clang, Git and nginx where the platform replay needs them; they are tools and external test participants, not implementation languages for BloodAPI. No production deployment or package release is part of the tooling migration.
