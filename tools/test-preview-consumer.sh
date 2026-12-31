#!/bin/sh
# Narrow end-to-end negative checks and an isolated real consumer qualification.
set -eu
if [ "$#" -ne 2 ] && { [ "$#" -ne 3 ] || [ "$3" != --negative-only ]; }; then
    echo 'usage: test-preview-consumer.sh FULL_SHA BLOOD_ARCHIVE [--negative-only]' >&2
    exit 2
fi
sha=$1 archive=$2
case "$archive" in /*) ;; *) archive=$(pwd)/$archive;; esac
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/preview-consumer-test.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
printf 'not a Blood archive\n' > "$work/bad.tar.gz"
if sh "$script_dir/qualify-preview-consumer.sh" "$sha" "$work/bad.tar.gz" > "$work/log" 2>&1; then
    echo 'bad archive unexpectedly qualified' >&2; exit 1
fi
grep -q 'SHA-256 mismatch' "$work/log" || { cat "$work/log" >&2; exit 1; }
if sh "$script_dir/qualify-preview-consumer.sh" 0000000000000000000000000000000000000000 "$archive" > "$work/log" 2>&1; then
    echo 'stale SHA unexpectedly qualified' >&2; exit 1
fi
grep -q 'candidate is not the current remote trunk commit' "$work/log" || { cat "$work/log" >&2; exit 1; }
if [ "$#" -eq 3 ]; then
    echo 'PASS bad archive and stale SHA refused'
    exit 0
fi
mkdir "$work/home"
printf '[url "https://invalid.example/"]\n    insteadOf = https://github.com/\n' > "$work/home/.gitconfig"
git init --quiet "$work/repo"
git -C "$work/repo" config --local url.https://invalid.example/.insteadOf https://github.com/
# Each override would break a consumer that honored the caller's environment or repo.
(
cd "$work/repo"
HOME="$work/home" XDG_CONFIG_HOME="$work/home" XDG_CACHE_HOME="$work/home" \
BLOOD_HOME="$work/home" BLOOD_STD_STORE=/nonexistent \
GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.https://invalid.example/.insteadOf \
GIT_CONFIG_VALUE_0=https://github.com/ GIT_DIR=/nonexistent \
HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 \
ALL_PROXY=http://127.0.0.1:1 NO_PROXY= \
https_proxy=http://127.0.0.1:1 http_proxy=http://127.0.0.1:1 \
all_proxy=http://127.0.0.1:1 no_proxy= \
sh "$script_dir/qualify-preview-consumer.sh" "$sha" "$archive"
)
echo 'PASS bad archive, stale SHA and ambient override isolation'
