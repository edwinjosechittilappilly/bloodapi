#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    printf 'Usage: sh %s OUTPUT_EXECUTABLE\n' "${0##*/}" >&2
    exit 2
fi
version=17.3.4
case "$(uname -s):$(uname -m)" in
    Darwin:arm64)
        target=darwin-arm64
        expected=0e0ba7dcb0cbf40745621735183e8122b23a8f1ab9765b8af5271f4048e9ff28
        ;;
    Linux:x86_64)
        target=linux-x86_64-musl
        expected=a3018cfecd29113cf400321da2e3318c40b28510fd07896aaa54864dbcad9387
        ;;
    *) printf 'No pinned validator for this host\n' >&2; exit 1 ;;
esac
if [ -e "$1" ] || [ -L "$1" ]; then
    printf 'Validator destination already exists\n' >&2
    exit 1
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-validator.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
base=jsonschema-$version-$target
curl --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 10 --max-time 60 \
    "https://github.com/sourcemeta/jsonschema/releases/download/v$version/$base.zip" -o "$work/$base.zip"
case "$target" in
    darwin-arm64) checksum=$(shasum -a 256 < "$work/$base.zip") ;;
    linux-x86_64-musl) checksum=$(sha256sum < "$work/$base.zip") ;;
esac
if [ "${checksum%% *}" != "$expected" ]; then
    printf 'Validator archive SHA-256 mismatch\n' >&2
    exit 1
fi
unzip -p "$work/$base.zip" "$base/bin/jsonschema" > "$work/jsonschema"
chmod +x "$work/jsonschema"
install -m 755 "$work/jsonschema" "$1"
