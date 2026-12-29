#!/bin/sh
set -eu

case "$#:${1-}" in
    3:--live) port=$2; document=$3 ;;
    1:*) server=$1 ;;
    *) printf 'Usage: sh %s LISTENER_BINARY | --live PORT OPENAPI_JSON\n' "${0##*/}" >&2; exit 2 ;;
esac
blood=${BLOOD:-blood}
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-generated.XXXXXXXX")
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [ -n "${server:-}" ]; then
    "$server" >"$tmp/server-out" 2>"$tmp/server-log" & pid=$!
    attempts=0
    until grep -q '^PORT [0-9][0-9]*$' "$tmp/server-log"; do
        if ! kill -0 "$pid" 2>/dev/null || [ "$attempts" -ge 100 ]; then
            echo 'Listener failed to announce its port' >&2
            cat "$tmp/server-log" >&2
            exit 1
        fi
        attempts=$((attempts + 1)); sleep .05
    done
    port=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$tmp/server-log")
    document=$tmp/openapi.json
    sed -n 's/^OPENAPI //p' "$tmp/server-log" > "$document"
fi
case "$port" in ''|*[!0-9]*) echo 'Invalid listener port' >&2; exit 2 ;; esac

validator=${JSONSCHEMA:-"$tmp/jsonschema"}
if [ -z "${JSONSCHEMA:-}" ]; then
    sh "$here/install-validator.sh" "$validator"
fi
mkdir "$tmp/generator" "$tmp/client"
cp "$here/package.blood" "$here/package.lock" "$here/generate.blood" "$tmp/generator/"
cp "$here/package.blood" "$here/package.lock" "$tmp/client/"
(
    cd "$tmp/generator"
    "$blood" pkg fetch
    cmp package.lock "$here/package.lock"
    "$blood" --frozen build native_oracle_generator.main -o "$tmp/generate"
)
"$tmp/generate" "$document" create > "$tmp/client/client.blood"
sed 's/"type":"object"/"type":"unsupported"/' "$document" > "$tmp/unsupported.json"
if cmp -s "$document" "$tmp/unsupported.json"; then
    echo 'Could not construct unsupported-schema control' >&2
    exit 1
fi
refuses_contract() {
    rc=0
    "$tmp/generate" "$1" create > "$tmp/rejected-client.blood" 2> "$tmp/rejected.log" || rc=$?
    if [ "$rc" -ne 1 ] || [ -s "$tmp/rejected-client.blood" ] || ! grep -Fx "$2" "$tmp/rejected.log"; then
        echo 'Generator did not refuse the unsupported contract as expected' >&2
        cat "$tmp/rejected.log" >&2
        exit 1
    fi
}
refuses_contract "$tmp/unsupported.json" 'Unsupported contract: expected object DTO'
jq '.paths["/tickets/{id}"].post.requestBody.content["application/json"].schema |=
    (.properties["${title}"] = .properties.title | del(.properties.title) | .required = ["${title}"])' \
    "$document" > "$tmp/unsupported-name.json"
refuses_contract "$tmp/unsupported-name.json" 'Unsupported contract: unsupported field name'
(cd "$tmp/client" && "$blood" --frozen build native_generated.main -o "$tmp/client-run")
"$tmp/client-run" "$port" "$tmp"

jq 'del(.info.title)' "$document" > "$tmp/invalid-openapi.json"
jq 'del(.paths["/tickets/{id}"].get.parameters)' "$document" > "$tmp/missing-get-parameter.json"
jq '.id = -1' "$tmp/response-201.json" > "$tmp/invalid-201.json"
jq '.errors[0].pointer = 99' "$tmp/response-422.json" > "$tmp/invalid-422.json"
sh "$here/validate.sh" "$validator" "$document" "$tmp/invalid-openapi.json" "$tmp/missing-get-parameter.json" \
    "$tmp/response-201.json" "$tmp/invalid-201.json" "$tmp/response-422.json" "$tmp/invalid-422.json"
printf '%s\n' 'PASS unsupported schema and field name refused without generated output'
printf '%s\n' 'PASS independent native OpenAPI validator and generated Blood client over loopback'
