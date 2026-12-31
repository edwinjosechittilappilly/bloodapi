# Deployment

BloodAPI is a source preview on Blood 0.0.28, not a production deployment profile. The examples use local listeners and synthetic data. Before exposing a service, evaluate identity, tenant boundaries, storage, concurrency, and network controls for your environment.

Read [Application lifecycle](core/lifecycle.md) for readiness, drain, time budgets, and trusted forwarding. The [support export example](../examples/support-triage/lifecycle/README.md) demonstrates health checks and admission. The [tenant authorization example](core/authorization.md) shows the separate gateway and application trust checks on its pinned Ubuntu fixture. The [compatibility evidence](compatibility/blood-toolchain.md) records tested toolchains and limitations.
