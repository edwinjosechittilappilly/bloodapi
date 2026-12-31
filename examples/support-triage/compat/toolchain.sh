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
short=
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$child" ]; then
        kill -TERM "$child" 2>/dev/null || :
        wait "$child" 2>/dev/null || :
    fi
    [ -z "$short" ] || rm -rf "$short"
    rm -rf "$work"
}
run_owned() {
    seconds=$1; shift
    # The nested replay can spend 0.25s quiescing, 3s confirming its
    # producer group, and up to 6s reaping its child; allow for snapshots too.
    BLOODAPI_SUPERVISOR_GRACE=12 /usr/bin/perl "$here/supervise.pl" "$seconds" "$@" & child=$!
    status=0
    wait "$child" || status=$?
    child=
    return "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/tmp" "$work/groups"
TMPDIR=$work/tmp
BLOODAPI_GROUP_REGISTRY=$work/groups
export TMPDIR BLOODAPI_GROUP_REGISTRY
if [ -n "$archive" ]; then
    cp "$archive" "$work/$name"
else
    curl --fail --silent --show-error --location --connect-timeout 15 --max-time 180 \
        "https://github.com/anomalyco/blood/releases/download/v$version/$name" -o "$work/$name"
fi
sh "$bootstrap" verify "$work/$name"
short=$(mktemp -d /tmp/bap.XXXXXXXX)
BLOODAPI_INGRESS_DIR=$short
export BLOODAPI_INGRESS_DIR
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
run_owned 180 sh -c 'cd "$1" && shift && exec "$@"' sh "$work/manifest" "$BLOOD" pkg fetch
cmp -s "$work/manifest/package.lock" "$here/package.lock" || { echo 'package fetch changed the pinned lock' >&2; exit 1; }
cp "$here/package.lock" "$work/original.lock"
run_owned 180 sh -c 'cd "$1" && shift && exec "$@"' sh "$here" "$BLOOD" pkg fetch --frozen
status=0
if [ "$#" -gt 0 ]; then
    run_owned 0 sh -c 'cd "$1" && shift && exec "$@"' sh "$here" "$@" || status=$?
fi
if ! cmp -s "$work/original.lock" "$here/package.lock"; then
    echo 'package.lock changed during a frozen probe' >&2
    status=1
fi
exit "$status"
