# Core 1.0 release status

**Not released.** Use the [Git-pinned source preview](preview.md) to evaluate BloodAPI. It is not a supported 1.0 package or a production deployment profile. See [the release requirements](../../SPEC.md#7-release-decision) for what changes that decision.

## What you can verify today

The [Blood 0.0.29 source-preview receipt](https://github.com/edwinjosechittilappilly/bloodapi/actions/runs/53051681050/attempts/1) covers `802e605bbbd2767a6c933914690379395e6e0bb8`. On Ubuntu 24.04 x86-64 and macOS 15 arm64, the qualification ran the frozen standalone Git consumer and the compatibility replay. It also built the native documentation. That receipt is historical: it does not qualify a different commit, an artifact, or a stable release.

| Core | Runnable evidence |
| --- | --- |
| C01–C02 · Types and errors | [Generate a client and validate its live contract](../core/typed-http.md); [exercise Problem Details](../core/problem-details.md). |
| C03–C04 · Lifecycle and access | [Watch the listener drain](../core/lifecycle.md); [test cross-tenant requests through the verified edge](../core/authorization.md). |
| C05 · Admission and local quotas | [Exhaust the weekly allowance independently of overload](../core/limits.md); [meter a protected route with no model](../core/provider-free.md). |
| C06–C07 · Streams and HTTP caching | [Replay an export through a real proxy](../core/streaming.md); [check public revalidation and protected `no-store`](../core/http-caching.md). |
| C08 · Decisions | [Evaluate a versioned routing decision without mutating a ticket](../core/decisions.md). |

The [0.0.29 pin change](https://github.com/edwinjosechittilappilly/bloodapi/pull/117) qualified the source-preview consumer and the previous `0.0.28` rollback. To test the preview, [verify the compiler archive](preview.md#inspect-a-candidate-without-changing-it) and [keep a revision you can return to](preview.md#use-a-preview-or-return-to-a-known-good-revision). Neither run is an upgrade drill for a published 1.0 artifact.

## Before tagging 1.0

| Gate | Evidence a maintainer still needs |
| --- | --- |
| Release candidate | Select one exact candidate and declare its supported targets and pinned Blood toolchain. Every C01–C08 check must pass on those targets before tagging. A successful compatibility job can still record failed checks; inspect its observations, not just its exit status. |
| Package and provenance | Select the distributable artifact, verify its provenance and dependency inventory, and install it on each advertised target. Run the generated client, adverse-input, tenant, proxy and restart/drain checks against that installation. A frozen Git checkout is not this check. |
| Compatibility | Review the public OpenAPI and client compatibility against the named baseline, including deliberate breaks. For a changed compiler pin, rehearse upgrade and rollback using unchanged consumer code on the named old and new pins. |
| Support and security | Name maintainers, the supported window and exclusions, the upgrade/rollback procedure and the incident path. Record the maintainer's release decision, and resolve any high or critical security or compatibility findings affecting the shipped package. |
| Publication | Verify the protected publisher and tag policy. Publish provenance, the dependency inventory, changelog, upgrade and rollback instructions, support window, and passing evidence with the release. The [source-preview workflow](preview.md#qualify-the-exact-commit) is read-only; it cannot publish any release. |

Optional batteries and live model credentials do not block a stable Core decision. Shipping any battery or claiming production support requires its own qualification; see the [delivery plan](../delivery-plan.md).
