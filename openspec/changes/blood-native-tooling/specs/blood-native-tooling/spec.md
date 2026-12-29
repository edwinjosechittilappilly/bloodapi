# Blood Native Tooling Delta

## ADDED Requirements

### Requirement: Run full compatibility qualification without Python
The documented local and CI qualification command SHALL verify the candidate toolchain and replay the compiler, schema, network, proxy, admission, deadline, and shutdown cases on the named target matrix. It SHALL distinguish failed assertions from known unsupported native behavior. A faster workflow SHALL NOT remove cases, targets, or independent contract verification.

#### Scenario: Replay from a clean checkout
- **WHEN** the documented command runs with the verified Blood candidate and required host tools, without Python
- **THEN** it exercises the same real listeners and independent contract checks, reports named case outcomes, and leaves no fixture processes behind

#### Scenario: Reject a bad candidate or harness failure
- **WHEN** the archive, locked dependency, generated client, or socket assertion is invalid
- **THEN** the platform check fails without representing the case as skipped or supported

### Requirement: Publish a navigable Blood-built documentation site
The documentation build SHALL use Blood to render canonical Markdown guides and example READMEs with local assets, validated navigation, and search. CI SHALL publish only the validated artifact from `trunk`, the repository's default branch. The deployment SHALL identify the same artifact from the same workflow run, with a verified content digest or platform-provided artifact identity. Changes to the generator and deployment workflow require independent review before merge.

#### Scenario: Read a guide from a nested Pages URL
- **WHEN** a developer opens a public guide under `/bloodapi/`, searches for a response field, and follows its result to an example
- **THEN** the guide, deep link, and assets resolve, and the example describes the command, input, and expected response

#### Scenario: Publish the validated artifact unchanged
- **WHEN** the reviewed `trunk` build passes validation
- **THEN** Pages receives only that run's validated artifact, not a rebuild or an artifact from another run

#### Scenario: Prevent a broken or unreviewed deployment
- **WHEN** a docs change has a broken internal target or is run from a pull request
- **THEN** the broken target fails validation and no pull-request artifact is deployed
