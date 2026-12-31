# BloodAPI examples

Start with [Simple Ticket](simple-ticket/README.md). It runs on a local port with no database, account, or API key. Run each example from its own directory and use the [pinned Blood compiler](../README.md#start-the-server).

| If you want to… | Run | What else you need |
| --- | --- | --- |
| Get a receipt back from your first API | [Simple Ticket](simple-ticket/README.md) | Clang, Git, and curl |
| See explicit request handling and call the API from Blood | [Hello Ticket](hello-ticket/README.md) | Clang, Git, and curl |
| Create, change, and delete a resource over HTTP | [Ticket lifecycle](ticket-lifecycle/README.md) | Clang, Git, curl, jq, and Perl |
| Sign in and see which tickets a support agent can access | [Protected Ticket Desk](protected-ticket-desk/README.md) | Ubuntu x86-64 and the container and ingress tools in its guide |
| Watch two replicas share a cache while checking permissions | [Queue catalog cache](support-triage/application-cache/README.md) | Ubuntu x86-64, Docker, and Chromium; the replay starts PostgreSQL and the local issuer |

For quotas, streaming, MCP tools, and more, use the [capability index](../docs/README.md#runnable-examples-by-capability). Each replay documents its inputs and expected results. The examples use synthetic data; none require real customer data or model credentials.

The standalone packages have their own lockfiles. If you're editing BloodAPI itself, [check your checkout](../CONTRIBUTING.md#check-your-checkout) and use the source-based replay to exercise your edits.
