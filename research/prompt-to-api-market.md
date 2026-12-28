# Prompt-to-API: market and product options

## Recommendation

Build an opt-in, code-first prompt endpoint battery. A team should be able to turn a prompt into a typed, authenticated endpoint that it owns and deploys. The first use case should be an internal operation with a stable output contract, such as extracting a support ticket's category and urgency. It should work without a dashboard, central prompt registry, or external prompt execution service.

## What already exists

| Product or approach | Verified capability | What BloodAPI can learn |
| --- | --- | --- |
| [Dify](https://docs.dify.ai/en/use-dify/publish/developing-with-apis) | Published apps and workflows expose REST APIs; callers authenticate with an app key. | Prompt/workflow serving is already a product category. Competing on one-click publishing alone is weak. |
| [Vellum](https://docs.vellum.ai/product/deployments/deployment-lifecycle-management) | Prompt and workflow deployments are callable via API; environments isolate releases, and releases can be promoted. | Version pinning and safe releases are expected features, not unique selling points. |
| [OpenAI prompting guide](https://developers.openai.com/api/docs/guides/prompting) | Recommends code-managed prompts, typed arguments, review, evals, release tags and feature flags; points owners of prompt objects to a migration guide. | Code-first is an existing approach. BloodAPI's opportunity is making its deployable API contract and policy easier to build. |
| [PromptLayer documentation](https://docs.promptlayer.com/features/prompt-registry/release-labels) and [company notice](https://www.promptlayer.com/blog/gorgias-uses-promptlayer-to-automate-customer-support-at-scale/) | Historical docs show release labels. The vendor's current notice says it is closing and its API will stay offline after a security incident involving customer provider keys. | Treat as a historical comparator, not an integration target. Store provider credentials in the customer's deployment and keep prompt artifacts portable. |

These sources establish that vendors and platforms have built for the workflow, not the size of the market, willingness to pay, or demand among Blood users. The old Gorgias case-study URL now serves a shutdown notice; do not use stale search excerpts as adoption evidence.

## Options

| Option | Customer value | Decision |
| --- | --- | --- |
| Typed prompt-to-endpoint | Publish a model-backed operation with stable input/output schemas, OpenAPI, auth and quotas. | Build first. |
| Prompt registry and release management | Let teams revise prompts independently of application releases. Adds access control, promotion, mutable state and audit work. | Start with Git and immutable versions. Add hosted or self-hosted registry adapters only after demand. |
| Workflow or agent-to-API | Wrap retrieval, branching, human approval and tool calls; expose durable state when needed. | Use existing durable run and tool interfaces rather than building a visual orchestrator. |
| OpenAI-compatible endpoint | Lets a named client SDK call the API without a custom client. Can constrain the product to wire semantics unrelated to an app endpoint. | Optional adapter against a specified contract and tested SDKs. |
| Natural language to API scaffold | Generate an API declaration, schema and test cases from a description. | CLI experiment later. Require review, schema validation and committed code; do not publish generated routes directly. |

## First product slice

- Define one operation with typed inputs, a validated result schema, a prompt template and immutable version, allowed model/settings, timeout and output budget. Keep API version separate from prompt version so compatible prompt changes do not break clients.
- Generate an OpenAPI operation and expose JSON. Add SSE when clients need progress or deltas; label partial data and only treat the terminal result as schema-validated. Return a typed failure for invalid provider output.
- Record template version, model and usage for each invocation. Keep raw prompts, request data and outputs out of default logs. Authorize the endpoint before model calls and apply per-tenant quota. Expose an MCP tool only with explicit opt-in and the same policy checks.
- Ship a local test harness with deterministic provider fixtures for contract, quota and failure tests. Run separate release evaluations against a curated dataset for accuracy, latency and cost. Roll back by selecting the previous reviewed artifact.
- Test the wedge with design partners who already ship a model-backed endpoint. Ask them to implement the same operation with their current stack and BloodAPI; compare time to first valid call, amount of glue code, and whether a prompt can be updated and rolled back without an API schema change. Track whether they bring a second endpoint. Do not infer a market from demo interest alone.

See [feature exploration](feature-exploration.md) for the underlying HTTP, streaming, webhook, caching and production controls.
