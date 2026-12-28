# Tasks

## 1. State and request lifecycle

- [ ] 1.1 Add startup/readiness/admission/drain state and health routes. Verify failed startup, dependency failure and recovery, and already accepted idle traffic after drain. Add the health and lifecycle guide.
- [ ] 1.2 Add route groups, ordered middleware and scoped cleanup. Verify prefix conflicts, enter/unwind order, partial upload behavior, and release on normal and short-circuit paths. Document a grouped route sample.

## 2. Bounded execution and explicit trust

- [ ] 2.1 Qualify receive limits, execution deadline, and drain deadline on Blood v0.0.25. Exercise an admitted export that completes and one that times out with cleanup and no latent work. Document limits and distinguish timed close from a reply. Keep the gate open if forced termination is unproved.
- [ ] 2.2 Implement direct/trusted-proxy policy and exact-origin CORS. Verify ignored spoofed forwarding, an ingress-replaced value, default-off behavior, denied origin, approved preflight and no admission bypass.

## 3. Deliver a verified example

- [ ] 3.1 Integrate the runnable support export and health example with a README explaining behavior, prerequisites, exact commands, sample requests, and expected success/timeout/denial outputs. Link it from the example and docs indexes.
- [ ] 3.2 Replay Blood v0.0.25 on macOS 15 arm64 and Ubuntu 24.04 x86-64, obtain independent exact-head review, apply findings and record CI evidence before merging.

## Workflow follow-up

- Close code-changing Beads after merge and archive the completed OpenSpec change.
