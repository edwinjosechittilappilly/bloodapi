# Support ticket contract guard candidate probe

A ticket integration needs to distinguish malformed JSON from an invalid ticket and must not receive a `201` with a response the documented contract rejects.

With the [compatibility prerequisites](README.md), run from this directory:

```sh
python3 contract_probe.py --archive /path/to/blood-0.0.25-<target>.tar.gz
```

The loopback listener wraps the unchanged [derived ticket operation](typed_README.md). The guard parses a complete matched request body before dispatch. It returns a redacted `400` for malformed JSON and normalizes the typed decoder's `422` to a redacted problem. Before writing a buffered `201`, it checks the fixture's declared `title` string `minLength: 1` against the decoded output. An empty title reaches the service but produces only a redacted `500` on the wire. Whitespace and an escaped Unicode title still produce `201`. A malformed body on an unmatched path preserves `404`.

This is an application-level proof for one buffered route. The syntax pass and the generated typed decoder read the request separately; the result check reads the serialized reply. This is not a general JSON Schema validator or a production design for avoiding duplicate parsing. It does not generate OpenAPI, produce field-level problems, undo an invalid response's side effects, or change transport-parser refusals. See the [toolchain evidence](../../../docs/compatibility/blood-toolchain.md) for those gates.
