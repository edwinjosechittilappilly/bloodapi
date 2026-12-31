#!/bin/sh
set -eu

version=0.0.29
host=$(uname -s):$(uname -m)
case "$host" in
    Darwin:arm64)
        target=macos-arm64
        expected=f9d08c66232ecf20ac9b57653e9556fd1f21e956e72cae2ba7cf829e303e7e86
        ;;
    Linux:x86_64)
        target=linux-x86_64
        expected=9b79537d6096747979ea1d63d92a14aacd4a041ab8e1b4c6e8e74329ab421083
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
