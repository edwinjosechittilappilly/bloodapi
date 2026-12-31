# Proposal

## Why

Today a simple typed BloodAPI server must copy an HTTP exchange adapter and several no-op layer choices before it can run. The example should center on what the endpoint accepts and returns, not on wiring that every public JSON service repeats.

## What Changes

- Add a small public typed HTTP entrypoint for loopback development that uses one route declaration and typed request/response schemas. It installs checked dispatch, exposes the generated OpenAPI contract, and runs the native server.
- Preserve existing registration and lifecycle primitives for applications that need custom exchanges, middleware, or the protected ingress profile.
- Make the package-installed example the reader's first Quick Start. Preserve the current Hello Ticket source as the explicit wiring walkthrough. Do not show uncompiled pseudocode as a runnable example.

## Capabilities

### New Capabilities

- `public-json-quickstart`: A runnable public JSON entrypoint with generated documentation and consistent checking without a consumer-authored exchange layer.

### Modified Capabilities

- None. Existing custom HTTP compositions retain their behavior.

## Impact

Additive BloodAPI package API, existing checked HTTP and OpenAPI code shared rather than copied, native tests and an independent frozen consumer. No compiler fork, Python, or compatibility break to existing endpoints. No immediate changes to protected or streaming composition.
