#!/bin/sh
# Independently validate an unmodified OpenAPI document and captured responses.
set -eu

if [ "$#" -ne 8 ]; then
    echo "usage: $0 JSONSCHEMA DOCUMENT BAD_DOCUMENT BAD_BINDINGS RESPONSE_201 BAD_201 RESPONSE_422 BAD_422" >&2
    exit 2
fi
cli=$1 document=$2 bad_document=$3 bad_bindings=$4 response_201=$5 bad_201=$6 response_422=$7 bad_422=$8
if [ "$("$cli" --version)" != 17.3.4 ]; then
    echo 'Sourcemeta JSON Schema CLI 17.3.4 is required' >&2
    exit 1
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-schema.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

fetch() {
    name=$1 url=$2 digest=$3
    if [ -n "${OPENAPI_SCHEMA_DIR:-}" ]; then
        cp "$OPENAPI_SCHEMA_DIR/$name.json" "$tmp/$name.json"
    else
        curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 10 --max-time 30 "$url" -o "$tmp/$name.json"
    fi
    if command -v sha256sum >/dev/null 2>&1; then
        actual=$(sha256sum < "$tmp/$name.json")
    else
        actual=$(shasum -a 256 < "$tmp/$name.json")
    fi
    actual=${actual%% *}
    if [ "$actual" != "$digest" ]; then
        echo "Unexpected digest for $name.json" >&2
        exit 1
    fi
}
fetch schema-base https://spec.openapis.org/oas/3.1/schema-base/2026-11-05 1256f323406523ca05f00f873c2d6425147c0e9e62905b2afd373756cd885228
fetch schema https://spec.openapis.org/oas/3.1/schema/2026-11-05 4751a7777357b26b09a9a61b9addd08081de2e65cf80d3ae0df2b4cd931b2d7b
fetch dialect https://spec.openapis.org/oas/3.1/dialect/2024-11-10 647f32dfff64949d5020a28ecd1af4ffeffb1e9c695f861a52255a8004e07460
fetch meta https://spec.openapis.org/oas/3.1/meta/2024-11-10 80706a9a404affedbf84ac4dc1328c9ce0d2a00804cdfc4d95c0ddd0053121dd

"$cli" validate "$tmp/schema-base.json" "$document" --resolve "$tmp/schema.json" --resolve "$tmp/dialect.json" --resolve "$tmp/meta.json"
"$cli" validate "$tmp/schema-base.json" "$bad_document" --resolve "$tmp/schema.json" --resolve "$tmp/dialect.json" --resolve "$tmp/meta.json" --invalid

# OpenAPI's document schema cannot require path-template variables to be bound.
# This fixture emits only operation-level parameters on the GET and POST routes.
bindings() {
    jq -e '
      .paths["/tickets/{id}"] as $ticket |
      [$ticket.get, $ticket.post] as $operations |
      (($operations | map(.operationId) | sort) == ["create", "read"]) and
      all($operations[];
        (.parameters // []) as $params |
        (($params | map(select(.in == "path") | [.name, .required])) == [["id", true]]) and
        (($params | group_by([.in, .name]) | all(.[]; length == 1)))
      )
    ' "$1" >/dev/null
}
bindings "$document" || { echo 'Missing or duplicate OpenAPI operation binding' >&2; exit 1; }
"$cli" validate "$tmp/schema-base.json" "$bad_bindings" --resolve "$tmp/schema.json" --resolve "$tmp/dialect.json" --resolve "$tmp/meta.json"
if bindings "$bad_bindings"; then
    echo 'Accepted GET without its required path parameter' >&2
    exit 1
fi
printf '%s\n' 'PASS OpenAPI GET and POST bind id; missing GET parameter refused'

# Evaluate the response schemas in the original document, not hand-written copies.
dialect=https://json-schema.org/draft/2020-12/schema
operation=/paths/~1tickets~1{id}/post
schema_201="$operation/responses/201/content/application~1json/schema"
schema_422="$operation/responses/422/content/application~1problem+json/schema"
"$cli" validate "$document" "$response_201" --default-dialect "$dialect" --entrypoint "$schema_201"
"$cli" validate "$document" "$bad_201" --default-dialect "$dialect" --entrypoint "$schema_201" --invalid
"$cli" validate "$document" "$response_422" --default-dialect "$dialect" --entrypoint "$schema_422"
"$cli" validate "$document" "$bad_422" --default-dialect "$dialect" --entrypoint "$schema_422" --invalid
printf '%s\n' 'PASS original OpenAPI, 201 and 422; invalid variants of all three rejected'
