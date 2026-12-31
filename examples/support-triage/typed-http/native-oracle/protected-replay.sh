#!/bin/sh
# Generate Blood DTO bindings from the protected document and replay one exchange.
set -eu
if [ "$#" -lt 6 ] || [ "$#" -gt 7 ]; then
    echo "usage: sh $0 SCHEMA_JSON EDGE AUTH_HEADER_FILE TENANT TICKET_ID EXPECTED_STATUS [EXPECTED_CLASS_OR_PROBLEM]" >&2
    exit 2
fi
document=$1 edge=$2 auth=$3 tenant=$4 ticket=$5 expected=$6 expectation=${7-}
case "$edge" in http://127.0.0.1:*) port=${edge#http://127.0.0.1:} ;; *) echo 'EDGE must be an IPv4 loopback HTTP origin' >&2; exit 2 ;; esac
case "$port" in ''|*[!0-9]*) echo 'Invalid port' >&2; exit 2 ;; esac
if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then echo 'Invalid port' >&2; exit 2; fi
case "$expected" in [1-5][0-9][0-9]) ;; *) echo 'Invalid expected status' >&2; exit 2 ;; esac
# Header is never expanded into argv, printed, or copied outside the private directory.
if ! jq -Rse 'test("^Authorization: Bearer [^\\r\\n]+\\n?$")' "$auth" >/dev/null; then
    echo 'Invalid Authorization header file' >&2; exit 2
fi
if ! printf '%s' "$tenant" | jq -Rse 'length > 0 and (explode | all(.[]; . >= 32 and . != 127))' >/dev/null; then
    echo 'Invalid tenant header' >&2; exit 2
fi
umask 077
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-protected.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
sed 's/^Authorization: Bearer //' "$auth" | tr -d '\n' > "$tmp/token"
jq -n --arg ticket "$ticket" '{ticket_id:$ticket}' > "$tmp/request.json"
# Always re-run the fail-closed generator on the supplied document.
jq -er -f "$here/protected-generate.jq" "$document" > "$tmp/client.blood"
cache=${PROTECTED_ORACLE_CACHE:-$tmp/cache}
mkdir -p "$cache"
key=$(cat "$tmp/client.blood" "$here/package.blood" "$here/package.lock" | shasum -a 256)
key=${key%% *}
if [ ! -f "$cache/$key" ]; then
    mkdir "$tmp/build"
    cp "$tmp/client.blood" "$here/package.blood" "$here/package.lock" "$tmp/build/"
    (cd "$tmp/build" && "${BLOOD:-blood}" pkg fetch >/dev/null && cmp package.lock "$here/package.lock" && "${BLOOD:-blood}" --frozen build protected_generated.main -o "$tmp/compiled")
    cp "$tmp/compiled" "$cache/$key"
fi
"$cache/$key" "$port" "$tmp/token" "$tenant" "$tmp/request.json" "$expected" "$tmp/response.json"
if [ -n "${PROTECTED_ORACLE_REDACTION_PATTERNS:-}" ]; then
    rc=0
    grep -F -q -f "$PROTECTED_ORACLE_REDACTION_PATTERNS" "$tmp/response.json" 2>/dev/null || rc=$?
    if [ "$rc" -ne 1 ]; then
        echo 'Response failed redaction check or patterns could not be read' >&2
        exit 1
    fi
fi
if ! jq -e --slurpfile document "$document" --arg status "$expected" --arg expect "$expectation" -f "$here/protected-validate.jq" "$tmp/response.json" >/dev/null; then
    echo 'Response violates documented schema, status, or expected outcome' >&2; exit 1
fi
printf 'PASS generated protected Blood client and documented HTTP %s\n' "$expected"
