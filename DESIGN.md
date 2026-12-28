# BloodAPI documentation design

## Reference

Use [blood-lang.org](https://blood-lang.org/) as the visual reference: an ink-dark canvas, crimson emphasis, prominent product lettering, and terminal and agent paths. Use Blood's [short guides](https://github.com/anomalyco/blood/tree/HEAD/docs/guide) as the editorial reference. BloodAPI uses original assets and local system fonts; it does not reuse upstream illustrations or imply affiliation.

## System

- Near-black reading surface, off-white body text, crimson links and focus rings. Use crimson for an action, active state, or product name rather than decoration.
- System sans for longer reading; system monospace for commands and workflow labels. Keep prose to a comfortable line length and code horizontally scrollable.
- On desktop, use a guide sidebar and on-page navigation. On narrow screens, use the built-in navigation drawer; keep search and the example link visible.
- On the landing page, lead with the example link, preview limits, then separate Terminal and Agent instructions. Use real wire examples in guides and no synthetic release claims.

Build from Markdown with MkDocs Material. Assets and search stay local. Preview binds to loopback, and CI builds without deploying.
