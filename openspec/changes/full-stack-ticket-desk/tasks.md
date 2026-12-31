# Tasks

## 1. Package and real local identity

- [ ] 1.1 Build the independent example from its manifest and lock without repo-relative BloodAPI sources; document the source revision and host prerequisites.
- [ ] 1.2 Start pinned Hydra, Oathkeeper and nginx with disposable fixture identities and the native private receiver. Cover exact local authorization-code callback, same-origin session cookie, logout and failure cleanup. Preserve baseline ingress replay.
- [ ] 1.3 Wire ticket, routing, quota and OpenAPI through the actual registered contracts. Exercise both tenant grants, a denied cross-tenant read, invalid checked input and metering without loading a provider.

## 2. Browser and walkthrough

- [ ] 2.1 Build the ticket desk with visible sign-in, a scoped ticket, decision and usage actions, and last-response inspection. Cover loading, empty, permission denial, validation, exhausted and unavailable states without browser-side fallback data.
- [ ] 2.2 Add the run command and checked wire examples to the example guide. Link it from the README and docs examples, with a short feature walkthrough at the end of the README. Preserve the existing examples.
- [ ] 2.3 Drive a browser from a fresh local server at desktop and mobile widths. Verify sign-in/switch, same-ID scope, independent requests and schemas, real 422 and 429, logout/revocation, keyboard use, and no token in browser storage or logs. Finish visual review, native checks and exact hosted fixture replay before merge.
