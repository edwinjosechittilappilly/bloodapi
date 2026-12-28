# Tasks

Tracked in Beads: `bloodapi-97n.5` and children `.1`–`.5`.

## 1. Qualify ingress and error ownership

- [x] 1.1 Build a loopback nginx-to-Blood proof and fill the design’s ownership matrix, including limit precedence and local `error_page` behavior. Record exact versions and default-log results. Keep the ingress and merge gates open if any required refusal cannot be normalized safely.

## 2. Shared Problems and application mapping

- [x] 2.1 Implement one typed RFC 9457 renderer and server-owned correlation for the C01 errors. Verify the old generated client still recognizes `422` and that response header/body IDs agree without trusting supplied values. Add error contract documentation.
- [x] 2.2 Add typed `401`, `403`, concealed `404`, and `409` outcomes; preserve auth challenges and concealment. Prove rejected requests do not run the mutation handler, and verify status, headers, and safe defaults in deterministic support examples.

## 3. Supported profile and verification

- [x] 3.1 After 1.1 passes, integrate the proven ingress mapping, explicit trust mode, and verified private upstream boundary. Test forged and duplicated IDs; direct mode ignores inbound IDs and issues its own. Check canaries in headers, bodies, nginx access/error logs, and Blood stdout/stderr. Document exact inputs and outputs and link the guides.
- [x] 3.2 Replay C02 and C01 on Blood v0.0.25 with macOS 15 arm64 and Ubuntu 24.04 x86-64 runners. Evidence: run `52354482815` on `821eec816f` passed both platforms and independent review found no remaining blockers for the documented scope.

## Workflow follow-up

- Close the C02 implementation and M0 refusal-seam Beads after merge; archive the completed change.
