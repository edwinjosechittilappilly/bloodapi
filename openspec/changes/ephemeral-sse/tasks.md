# Tasks

## 1. C06 stream implementation

- [ ] 1.1 After M1 and M0 stream seam qualification, add typed ephemeral dispatch and explicit no-store response head; require C04 authorization and C03/C05 admission before producer invocation or response commit, retaining ownership until producer stops and joins. Generate `text/event-stream` OpenAPI from the same declaration.
- [ ] 1.2 Implement bounded queue and event size, backpressure, heartbeat, idle/total deadlines, cancellation, validated final success and terminal error; never retry after visible output.
- [ ] 1.3 Test revoked, cross-tenant, over-quota and unavailable requests each reject before headers with zero producer calls; verify generated OpenAPI media type. Test pre-header Problem Details, post-header error, invalid final output, truncation, slow reader, overflow, disconnect, deadline and drain with no leaked slot, latent producer or duplicate release.

## 2. C06 real-wire acceptance

- [ ] 2.1 Deliver non-model support export under `examples/support-triage/` and `docs/core/streaming.md` with prerequisites, exact run commands, request, progress, final success, error and incomplete EOF examples, configured limits and explicit no replay; coordinate both documentation and example index links with integration owner before merge.
- [ ] 2.2 With pinned Blood and a real nginx proxy, independently observe first complete progress before producer finishes, no-store, heartbeat, final result validation, stalled-reader boundedness, overflow, abrupt disconnect cancellation and slot reacquisition, upstream timeout, proxy truncation and active drain. Record actual pin, platform and observed timing; a known `no-cache` direct writer or unproved cancellation blocks qualification.
- [ ] 2.3 Independently replay documented success and failure on the exact PR head, compare wire fixtures and OpenAPI to guide and index links, and require distinct model-vendor reviewers and hosted CI before merge; no synthetic or credential-dependent substitution for live socket evidence.
