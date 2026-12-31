#!/bin/sh
set -eu

version=0.0.28
host=$(uname -s):$(uname -m)
case "$host" in
    Darwin:arm64)
        target=macos-arm64
        expected=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1
        ;;
    Linux:x86_64)
        target=linux-x86_64
        expected=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b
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
