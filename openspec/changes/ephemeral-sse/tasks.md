# Tasks

## 1. C06 stream implementation

- [ ] 1.1 After M1 and M0 stream seam qualification, add typed ephemeral dispatch and explicit no-store response head; retain C04 checks and C03/C05 admission ownership until producer stops and joins.
- [ ] 1.2 Implement bounded queue and event size, backpressure, heartbeat, idle/total deadlines, cancellation, validated final success and terminal error; never retry after visible output.
- [ ] 1.3 Test pre-header Problem Details, post-header typed error, invalid final output, no final event on truncation, slow reader and queue overflow, disconnect, deadline and drain; assert no leaked slot or latent producer and no duplicate release.

## 2. C06 real-wire acceptance

- [ ] 2.1 Deliver non-model support export under `examples/support-triage/` and `docs/core/streaming.md` with runnable request, progress, final success, error and incomplete EOF examples, configured limits and explicit no replay.
- [ ] 2.2 With pinned Blood and a real nginx proxy, independently observe first complete progress before producer finishes, no-store, heartbeat, final result validation, stalled-reader boundedness, overflow, abrupt disconnect cancellation and slot reacquisition, upstream timeout, proxy truncation and active drain. Record actual pin, platform and observed timing; a known `no-cache` direct writer or unproved cancellation blocks qualification.
- [ ] 2.3 Independently replay documented success and failure on the exact PR head, compare wire fixtures to guide, and require different-vendor review and hosted CI before merge; no synthetic or credential-dependent substitution for live socket evidence.
