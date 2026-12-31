#!/bin/sh
# Rehearse the recorded migration only; never modify the invoking checkout.
set -eu

stage=
if [ "${1-}" = --stage ]; then
    [ "$#" -ge 2 ] || { echo 'Missing absolute stage directory' >&2; exit 2; }
    case "$2" in /*) stage=$2 ;; *) echo 'Stage directory must be absolute' >&2; exit 2 ;; esac
    shift 2
fi
case $# in 0|1) ;; *) echo "Usage: sh $0 [--stage ABSOLUTE_DIRECTORY] [archive]" >&2; exit 2 ;; esac
exec env -i PATH="$PATH" sh -eu -s -- "$stage" "$@" <<'REPLAY'
fail() { printf 'migration replay: %s\n' "$*" >&2; exit 1; }
stage=$1; shift
case $# in 0|1) ;; *) fail 'unexpected arguments' ;; esac
if [ -n "$stage" ] && { [ -e "$stage" ] || [ -L "$stage" ]; }; then fail 'stage directory must not exist'; fi
scratch=$(mktemp -d "${TMPDIR:-/tmp}/blood-migration.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$scratch/home" "$scratch/toolchain"
export HOME="$scratch/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
case "$(uname -s):$(uname -m)" in
    Darwin:arm64) target=macos-arm64; expected=d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028 ;;
    Linux:x86_64) target=linux-x86_64; expected=48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6 ;;
    *) fail 'unsupported host' ;;
esac
root=$(git rev-parse --show-toplevel) || fail 'not in a Git checkout'
if [ -n "$stage" ]; then
    source_root=$(CDPATH= cd -- "$root" && pwd -P) || fail 'cannot resolve source directory'
    parent=$(CDPATH= cd -- "$(dirname -- "$stage")" && pwd -P) || fail 'stage parent must exist'
    stage=$parent/${stage##*/}
    case "$stage/" in "$source_root/"*) fail 'stage directory must be outside the source checkout';; esac
fi
state=$(git --no-optional-locks -C "$root" status --porcelain --untracked-files=all) || fail 'cannot determine source checkout state'
[ -z "$state" ] || fail 'source checkout is dirty'
revision=$(git -C "$root" rev-parse HEAD)
# Avoid accidentally rehearsing a different source pin.
grep -Eq '^[[:space:]]*toolchain: "0\.0\.25"[[:space:]]*$' "$root/workspace.blood" || fail 'expected active toolchain 0.0.25'
source=5e39bf1df33b6f948a10ad29dc8060682bf0233d
remote=$(GIT_CEILING_DIRECTORIES="$scratch" git -C "$scratch" ls-remote https://github.com/anomalyco/blood.git refs/tags/v0.0.26) || fail 'cannot verify upstream tag'
[ "$remote" = "$(printf '%s\t%s' "$source" refs/tags/v0.0.26)" ] || fail 'upstream source tag mismatch'
name=blood-0.0.26-$target.tar.gz
input=$scratch/$name
if [ $# -eq 1 ]; then
    case "$1" in /*) archive=$1 ;; *) archive=./$1 ;; esac
    cp "$archive" "$input"
else
    curl -fL --connect-timeout 15 --max-time 180 -o "$input" "https://github.com/anomalyco/blood/releases/download/v0.0.26/$name"
fi
case "$target" in
    macos-arm64) checksum=$(shasum -a 256 < "$input") ;;
    linux-x86_64) checksum=$(sha256sum < "$input") ;;
esac
actual=${checksum%% *}
[ "$actual" = "$expected" ] || fail "archive SHA-256 mismatch: expected $expected, got $actual"
printf 'Source revision: %s\nUpstream tag: v0.0.26 %s\nArchive: %s sha256:%s\n' "$revision" "$source" "$name" "$actual"
tar -xzf "$input" -C "$scratch/toolchain"
git clone -q --no-local --no-checkout "$root" "$scratch/checkout"
git -C "$scratch/checkout" checkout -q --detach "$revision"
cd "$scratch/checkout"
state=$(git status --porcelain --untracked-files=all) || fail 'cannot determine candidate checkout state'
[ -z "$state" ] || fail 'candidate checkout is dirty'
export BLOOD_TOOLCHAIN=local BLOOD_CACHE_DIR="$scratch/cache" BLOOD_PKG_CACHE="$scratch/packages" XDG_CACHE_HOME="$scratch/xdg"
blood=$scratch/toolchain/blood
[ -x "$blood" ] && [ -f "$scratch/toolchain/std-store/sysroot.k2" ] || fail 'verified archive lacks the compiler or bundled standard-library store'
export BLOOD_STD_STORE="$scratch/toolchain/std-store" BLOOD_TOOLCHAIN_AUTO=0
reported=$("$blood" --version) || fail 'cannot read candidate compiler version'
case "$reported" in 'blood 0.0.26'|'blood 0.0.26 '*) ;; *) fail "unexpected candidate compiler version: $reported" ;; esac
printf '\nCompiler version:\n%s\n' "$reported"
if [ -n "$stage" ]; then
    mkdir -m 700 "$stage" || fail 'cannot create private stage directory'
    mv "$scratch/checkout" "$scratch/toolchain" "$stage/"
    cd "$stage/checkout"
    blood=$stage/toolchain/blood
    export BLOOD_STD_STORE="$stage/toolchain/std-store"
    printf '%s\n%s\n%s\n' "$revision" "$source" "$actual" >"$stage/verified-source"
fi
printf '\nUpdating package lock:\n'
"$blood" pkg update
/bin/sh tools/check-official-compiler-locks.sh package.lock
lock_only() {
    state=$(git status --porcelain --untracked-files=all) || fail 'cannot determine candidate checkout state'
    [ "$state" = ' M package.lock' ] || fail 'expected exactly one modified package.lock and no other changes'
}
lock_only
printf '\nPackage lock diff:\n'
git diff --no-ext-diff -- package.lock
printf '\nDry rewrite:\n'
"$blood" rewrite --to 0.0.26 --from 0.0.25
lock_only
printf '\nApplying rewrite:\n'
"$blood" rewrite --to 0.0.26 --from 0.0.25 --apply --allow-dirty
printf '\nMigration diff:\n'
git diff --no-ext-diff
printf '\nFetching and checking candidate:\n'
"$blood" pkg fetch
/bin/sh tools/check-official-compiler-locks.sh package.lock
"$blood" --frozen check
printf '\nMigration replay passed; no pin was promoted. Review the diff and upstream UPGRADE.md.\n'
REPLAY
