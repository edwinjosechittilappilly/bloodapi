# Signed webhook inbox witness

Run a signed `ticket.updated` through an HTTPS gateway into a native Blood SQLite inbox. This synthetic qualification fixture is not a deployment example or a supported webhook adapter.

## Run the witness

Use Blood **0.0.30**, Clang 16+ on Linux x86-64, upstream Clang 18+ on AArch64, or Apple Clang 17+ on macOS arm64, plus Node **26.13.1**, npm **11.20.0**, the `sqlite3` CLI, and OpenSSL. Run from the repository root on Linux or macOS:

```sh
sh examples/support-triage/webhook-inbox/qualification/wire.sh
```

The script fetches the locked dependencies and creates its own TLS certificate, socket, and database. It removes these after the run. You do not need a webhook account or secret. Use plain decimal integers for `schema_version` and `data.revision`. The test reopens SQLite independently and checks that two concurrent `202` responses left one pending item with the original bytes intact. It then consumes the item and verifies a single ticket revision change.

The wire witness also checks a sealed restore. It refuses an older, altered, or incomplete copy before starting either admission or consumption. A separate record binds the latest closed SQLite snapshot to its store identity, schema, and generation. The fixture durably invalidates the checkpoint before starting work and will not automatically take over an interrupted writer's lock.

## Check process interruption

```sh
sh examples/support-triage/webhook-inbox/qualification/crash.sh
```

This builds an instrumented copy of the real native writer and kills it on each side of `COMMIT`. Neither initial request gets `202`. The retry creates the missing work after a rollback, or acknowledges the already committed work without duplicating it.

## Check retention and schema upgrades

The wire witness keeps exact inbox bytes through eight days after the event time, then removes completed rows in one transaction. Pending work is left intact. It signs a new attempt for the same expired event and checks that the deleted entry cannot be recreated.

It also starts from schema v1 and checks an explicit upgrade to v2. The restore authority remains closed while the native writer migrates the verified snapshot. A newer schema or failed migration cannot start work.

The [qualification profile](../../../research/webhook-verifier-profile.md) still requires independently qualified clock health and boundary isolation. These tests use a disposable local filesystem; they do not prove power-loss durability or cover outgoing webhooks.
