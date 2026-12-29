#!/bin/sh
# Only an exact Git tree comparison may skip the runtime qualification matrix.
set -eu

if [ "$#" -eq 2 ] &&
    base=$(git rev-parse --verify --end-of-options "$1^{commit}" 2>/dev/null) &&
    head=$(git rev-parse --verify --end-of-options "$2^{commit}" 2>/dev/null) &&
    git merge-base --is-ancestor "$base" "$head" &&
    git diff --quiet --no-ext-diff --no-renames "$base" "$head" -- . \
        ':(top,exclude,literal)README.md' \
        ':(top,exclude,glob)docs/**' \
        ':(top,exclude,glob)site/**'
then
    printf '%s\n' docs
else
    printf '%s\n' full
fi
