# Signed webhook inbox witness

Run a signed `ticket.updated` through an HTTPS gateway into a native Blood SQLite inbox. This synthetic qualification fixture is not a deployment example or a supported webhook adapter.

## Run the witness

Use Blood **0.0.29**, Node **26.13.1**, npm **11.20.0**, the `sqlite3` CLI, and OpenSSL. Run from the repository root on Linux or macOS:

```sh
sh examples/support-triage/webhook-inbox/qualification/wire.sh
```

The script fetches the locked dependencies and creates its own TLS certificate, socket, and database. It removes these after the run. You do not need a webhook account or secret. Use plain decimal integers for `schema_version` and `data.revision`. The test reopens SQLite independently and checks that two concurrent `202` responses left one pending item with the original bytes intact. It then consumes the item and verifies a single ticket revision change.

For a store-only run, use `sh examples/support-triage/webhook-inbox/store/smoke.sh` after fetching the store's locked Blood dependencies. This covers scoped identities, authorization, revision conflicts, and one local effect. The [qualification profile](../../../research/webhook-verifier-profile.md) also requires process-crash and restore proof, independent clock health, payload retention, and isolation before support can be claimed. This witness does not send outgoing webhooks.
