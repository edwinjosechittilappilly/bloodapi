# Support ticket contract guard candidate probe

A ticket integration needs to distinguish malformed JSON from an invalid ticket and must not receive a `201` with a response the documented contract rejects.

Install the [pinned Blood compiler](README.md), Clang 16+ on Linux x86-64, upstream Clang 18+ on AArch64, or Apple Clang 17+ on macOS arm64, and Git. Run from this directory:

```sh
(
  set -e
  work=$(mktemp -d)
  trap 'rm -r "$work"' EXIT
  blood pkg fetch
  blood --frozen build triage_contract.main -o "$work/listener"
  blood --frozen run triage_contract_check.main -- "$work/listener"
)
```

The probe prints `PASS malformed JSON 400, typed input 422, redacted invalid output 500, valid DTO 201`. The [combined compatibility replay](README.md) runs the same check on the verified candidate artifact.

The loopback listener wraps the unchanged [derived ticket operation](typed_README.md). The guard parses a complete matched request body before dispatch. It returns a redacted `400` for malformed JSON and normalizes the typed decoder's `422` to a redacted problem. Before writing a buffered `201`, it checks the fixture's declared `title` string `minLength: 1` against the decoded output. An empty title reaches the service but produces only a redacted `500` on the wire. Whitespace and an escaped Unicode title still produce `201`. A malformed body on an unmatched path preserves `404`.

This is an application-level proof for one buffered route. The syntax pass and the generated typed decoder read the request separately; the result check reads the serialized reply. This is not a general JSON Schema validator or a production design for avoiding duplicate parsing. It does not generate OpenAPI, produce field-level problems, undo an invalid response's side effects, or change transport-parser refusals. See the [toolchain evidence](../../../docs/compatibility/blood-toolchain.md) for those gates.
