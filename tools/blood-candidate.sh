#!/bin/sh
set -eu

version=0.0.25
host=$(uname -s):$(uname -m)
case "$host" in
    Darwin:arm64)
        target=macos-arm64
        expected=d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566
        ;;
    Linux:x86_64)
        target=linux-x86_64
        expected=0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84
        ;;
    *)
        printf 'no pinned Blood artifact for %s\n' "$host" >&2
        exit 1
        ;;
esac

archive=blood-$version-$target.tar.gz
case "$#:${1-}" in
    1:tag) printf 'v%s\n' "$version" ;;
    1:name) printf '%s\n' "$archive" ;;
    2:verify)
        case "$target" in
            macos-arm64) checksum=$(shasum -a 256 < "$2") ;;
            linux-x86_64) checksum=$(sha256sum < "$2") ;;
        esac
        actual=${checksum%% *}
        if [ "$actual" != "$expected" ]; then
            printf 'Blood archive SHA-256 mismatch: expected %s, got %s\n' "$expected" "$actual" >&2
            exit 1
        fi
        printf '%s verified sha256:%s\n' "$archive" "$actual"
        ;;
    *)
        printf 'Usage: sh %s {tag|name|verify ARCHIVE}\n' "${0##*/}" >&2
        exit 2
        ;;
esac
