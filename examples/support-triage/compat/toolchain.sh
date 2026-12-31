#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
bootstrap=$root/tools/blood-candidate.sh
archive=
if [ "${1-}" = --archive ]; then
    [ "$#" -ge 2 ] || { echo 'Missing archive path' >&2; exit 2; }
    archive=$2; shift 2
fi
if [ "${1-}" = -- ]; then shift; fi
overrides=$(env | sed -n 's/^\(BLOOD_[A-Za-z0-9_]*\)=.*/\1/p' | sort | tr '\n' ' ')
[ -z "$overrides" ] || { echo "clear ambient Blood settings first: $overrides" >&2; exit 1; }
name=$(sh "$bootstrap" name)
version=$(sh "$bootstrap" tag); version=${version#v}
pins=$(sed -n 's/^[[:space:]]*toolchain:[[:space:]]*"\([^"]*\)"[[:space:]]*,\{0,1\}[[:space:]]*$/\1/p' "$here/package.blood")
[ "$pins" = "$version" ] || { echo "fixture manifest toolchain must be exactly $version" >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-compat.XXXXXXXX")
child=
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$child" ]; then
        members=$(ps -A -o pid= -o ppid= | awk -v root="$child" '
            { p[NR]=$1; parent[NR]=$2 }
            END { found[root]=1; for (n=0;n<NR;n++) { changed=0; for (i=1;i<=NR;i++)
                if ((parent[i] in found) && !(p[i] in found)) { found[p[i]]=1; changed=1 }
                if (!changed) break } for (id in found) print id }')
        kill -TERM "$child" 2>/dev/null || :
        sleep 1
        kill -KILL $members 2>/dev/null || :
        wait "$child" 2>/dev/null || :
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if [ -n "$archive" ]; then
    cp "$archive" "$work/$name"
else
    curl --fail --silent --show-error --location --connect-timeout 15 --max-time 180 \
        "https://github.com/anomalyco/blood/releases/download/v$version/$name" -o "$work/$name"
fi
sh "$bootstrap" verify "$work/$name"
mkdir "$work/toolchain" "$work/manifest"
tar -xzf "$work/$name" -C "$work/toolchain"
BLOOD=$work/toolchain/blood
[ -f "$BLOOD" ] && [ -f "$work/toolchain/std-store/sysroot.k2" ] || { echo 'verified archive lacks the compiler or bundled standard-library store' >&2; exit 1; }
BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0
BLOOD_PKG_OFFICIAL_REPO=https://github.com/anomalyco/blood.git
BLOOD_PKG_CACHE=$work/packages BLOOD_CACHE_DIR=$work/build-cache BLOOD_STD_STORE=$work/toolchain/std-store
export BLOOD BLOOD_TOOLCHAIN BLOOD_TOOLCHAIN_AUTO BLOOD_PKG_OFFICIAL_REPO BLOOD_PKG_CACHE BLOOD_CACHE_DIR BLOOD_STD_STORE
reported=$("$BLOOD" --version)
case "$reported" in "blood $version"|"blood $version "*) ;; *) echo "unexpected Blood version: $reported" >&2; exit 1 ;; esac
printf '%s\n' "$reported"
cp "$here/package.blood" "$here/package.lock" "$work/manifest/"
(cd "$work/manifest" && "$BLOOD" pkg fetch)
cmp -s "$work/manifest/package.lock" "$here/package.lock" || { echo 'package fetch changed the pinned lock' >&2; exit 1; }
cp "$here/package.lock" "$work/original.lock"
(cd "$here" && "$BLOOD" pkg fetch --frozen)
status=0
if [ "$#" -gt 0 ]; then
    (cd "$here" && exec "$@") & child=$!
    wait "$child" || status=$?
    child=
fi
if ! cmp -s "$work/original.lock" "$here/package.lock"; then
    echo 'package.lock changed during a frozen probe' >&2
    status=1
fi
exit "$status"
