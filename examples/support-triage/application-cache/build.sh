#!/bin/sh
set -eu
umask 077

if [ "$#" -ne 1 ]; then
    echo "Usage: sh $0 OUTPUT_BINARY" >&2
    exit 2
fi
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
out_dir=$(CDPATH= cd -- "$(dirname -- "$1")" && pwd)
output="$out_dir/$(basename -- "$1")"
if [ -e "$output" ] || [ -L "$output" ]; then
    echo 'Output binary already exists' >&2
    exit 2
fi
blood=${BLOOD:-blood}
blood=$(command -v "$blood")
scratch=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-catalog-build.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
package=examples/support-triage/application-cache
mkdir -p "$scratch/$package"
cp "$here"/*.blood "$scratch/$package/"
cp "$root/package.blood" "$scratch/package.blood"
cp -R "$root/src" "$scratch/src"
cp "$here/workspace.fixture" "$scratch/workspace.blood"
cp "$here/package.lock" "$scratch/package.lock"
cd "$scratch"
"$blood" pkg fetch
cmp "$here/package.lock" package.lock
"$blood" --frozen build support_catalog.main -o "$output"
cmp "$here/package.lock" package.lock
