#!/bin/sh
set -eu

version=0.0.30
host=$(uname -s):$(uname -m)
case "$host" in
    Darwin:arm64)
        target=macos-arm64
        expected=302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed
        ;;
    Linux:x86_64)
        target=linux-x86_64
        expected=634709a5df3dcea0b6922ad6d48c426cfe92987f1457c4a13e678ab4915cf1ab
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
