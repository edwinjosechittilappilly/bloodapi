# BloodAPI examples

Start with [Simple Ticket](simple-ticket/README.md). It runs on a local port with no database, account, or API key. Use the [pinned Blood compiler](../README.md#start-the-server) and follow each guide’s starting directory.

| If you want to… | Run | What else you need |
| --- | --- | --- |
| Get a receipt back from your first API | [Simple Ticket](simple-ticket/README.md) | Clang, Git, and curl |
| Browse and revalidate public listings from a Blood-rendered page | [Catalog Browser](catalog-browser/README.md) | Clang, Git, and a browser; curl for the wire example |
| Request a book pickup and see form errors without frontend JavaScript | [Library Holds](library-holds/README.md) | Clang, Git, and a browser; curl for the JSON API |
| See explicit request handling and call the API from Blood | [Hello Ticket](hello-ticket/README.md) | Clang, Git, and curl |
| Create, change, and delete a resource over HTTP | [Ticket lifecycle](ticket-lifecycle/README.md) | Clang, Git, curl, jq, and Perl |
| Sign in and see which tickets a support agent can access | [Protected Ticket Desk](protected-ticket-desk/README.md) | Ubuntu 24.04 x86-64 and the container and ingress tools in its guide |
| Watch two replicas share a cache while checking permissions | [Queue catalog cache](support-triage/application-cache/README.md) | Ubuntu 24.04 x86-64, Docker, Node 22, and Chromium. See the guide for socket-isolation permissions and the rest of the setup. |
| Retry a signed event without creating two inbox items | [Signed webhook](../docs/batteries/webhook-ingestion.md) | Clang, Git, Node 26.13.1, npm 11.20.0, SQLite CLI, and OpenSSL |

For quotas, streaming, MCP tools, and more, use the [capability index](../docs/README.md#runnable-examples-by-capability). Each replay documents its inputs and expected results. The examples use synthetic data; none require real customer data or model credentials.

The standalone packages have their own lockfiles. If you're editing BloodAPI itself, [check your checkout](../CONTRIBUTING.md#check-your-checkout) and use the source-based replay to exercise your edits.
