#!/bin/sh
# Run one native comparison phase, not a seal or permission to promote.
# Usage: sh run-blood-028-phase.sh SOURCE_DIR FULL_SHA PHASE TARGET ARCHIVE_SHA256 ARCHIVE ABSOLUTE_NEW_OUTPUT RUN_ID RUN_ATTEMPT
# PHASE is baseline/rollback (0.0.25) or candidate (0.0.28). Run each
# independently. Compare full raw logs and classify observations against the
# untouched baseline and rollback; a zero harness status alone is insufficient.
# Protected issuer/Desk, GitHub provenance, upstream tag, source review, and
# cross-host comparisons remain separate mandatory gates. Run IDs are labels,
# not authenticated provenance; the future trusted workflow must bind them to
# the actual GitHub attempt and artifacts. No secrets are passed into the
# isolated source. Existing output directories are always rejected.
set -eu
fail() { printf 'blood native phase: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 9 ] || fail 'expected SOURCE_DIR FULL_SHA PHASE TARGET ARCHIVE_SHA256 ARCHIVE ABSOLUTE_NEW_OUTPUT RUN_ID RUN_ATTEMPT'
source=$1 sha=$2 phase=$3 target=$4 supplied=$5 archive=$6 output=$7 run_id=$8 attempt=$9
for id in "$run_id" "$attempt"; do
    case "$id" in ''|0*|*[!0-9]*) fail 'invalid run identity' ;; esac
    [ "${#id}" -le 15 ] || fail 'invalid run identity'
done
case "$sha" in ''|*[!0-9a-f]*) fail 'invalid full source SHA' ;; esac
[ "${#sha}" -eq 40 ] || fail 'invalid full source SHA'
case "$phase" in baseline|rollback) version=0.0.25 ;; candidate) version=0.0.28 ;; *) fail 'invalid phase' ;; esac
case "$(uname -s):$(uname -m):$target:$version" in
    Darwin:arm64:macos-arm64:0.0.25) expected=d480f13c805a11a829297fd5dcc9cb0cef71fbcbbacae87725dd3edaabdbe566 ;;
    Linux:x86_64:linux-x86_64:0.0.25) expected=0c5e90877eda2a174500dbe02f37b35b0c5e771a7e60919b3eb42cb517fd7e84 ;;
    Darwin:arm64:macos-arm64:0.0.28) expected=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1 ;;
    Linux:x86_64:linux-x86_64:0.0.28) expected=6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b ;;
    *) fail 'target does not match host' ;;
esac
[ "$supplied" = "$expected" ] || fail 'archive digest is not the locked official digest'
case "$output" in /*) ;; *) fail 'output must be absolute' ;; esac
case "$archive" in /*) ;; *) archive=$PWD/$archive ;; esac
source=$(CDPATH= cd -- "$source" && pwd -P) || fail 'cannot resolve source checkout'
parent=$(CDPATH= cd -- "$(dirname -- "$output")" && pwd -P) || fail 'output parent must exist'
output=$parent/${output##*/}
case "$output/" in "$source/"*) fail 'output must be outside the source checkout' ;; esac
tools=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
# Strip credentials, proxy and ambient compiler/Git configuration before using
# the supplied checkout or archive. Only the trusted tools directory is reused.
exec env -i PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C TZ=UTC \
    /bin/sh -eu -s -- "$source" "$sha" "$phase" "$target" "$version" "$expected" "$archive" "$output" "$tools" "$run_id" "$attempt" <<'PHASE'
fail() { printf 'blood native phase: %s\n' "$*" >&2; exit 1; }
source=$1 sha=$2 phase=$3 target=$4 version=$5 expected=$6 archive=$7 output=$8 tools=$9 run_id=${10} attempt=${11}
umask 077
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0
clean_source() {
    top=$(git -C "$source" rev-parse --show-toplevel) && [ "$top" = "$source" ] || return 1
    head=$(git -C "$source" rev-parse HEAD) && [ "$head" = "$sha" ] || return 1
    status=$(git --no-optional-locks -C "$source" status --porcelain --untracked-files=all) || return 1
    [ -z "$status" ]
}
clean_source || fail 'source must be a clean checkout at the exact SHA'
mkdir "$output" || fail 'output must be a new directory'
work=$(mktemp -d /tmp/blood028phase.XXXXXXXX) || fail 'cannot create isolated workspace'
trap 'trap "" HUP INT TERM; rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/home" "$work/tmp" "$work/cache" "$work/packages" "$work/xdg" "$work/tool" "$work/groups" "$work/ingress"
export HOME="$work/home" TMPDIR="$work/tmp" XDG_CACHE_HOME="$work/xdg" BLOOD_CACHE_DIR="$work/cache" BLOOD_PKG_CACHE="$work/packages"
export BLOODAPI_GROUP_REGISTRY="$work/groups" BLOODAPI_INGRESS_DIR="$work/ingress"
cp "$archive" "$work/archive.tar.gz" || fail 'cannot copy compiler archive'
case "$target" in macos-arm64) actual=$(shasum -a 256 < "$work/archive.tar.gz") ;; linux-x86_64) actual=$(sha256sum < "$work/archive.tar.gz") ;; esac
[ "${actual%% *}" = "$expected" ] || fail 'archive SHA-256 mismatch'
tar -xzf "$work/archive.tar.gz" -C "$work/tool" || fail 'cannot extract compiler archive'
BLOOD=$work/tool/blood BLOOD_STD_STORE=$work/tool/std-store BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0
export BLOOD BLOOD_STD_STORE BLOOD_TOOLCHAIN BLOOD_TOOLCHAIN_AUTO
[ -x "$BLOOD" ] && [ -f "$BLOOD_STD_STORE/sysroot.k2" ] || fail 'archive lacks compiler or standard store'
reported=$($BLOOD --version) || fail 'compiler version failed'
case "$reported" in "blood $version"|"blood $version "*) ;; *) fail 'compiler version mismatch' ;; esac
git clone -q --no-local --no-checkout "$source" "$work/source" || fail 'cannot clone exact source'
git -C "$work/source" checkout -q --detach "$sha" || fail 'cannot checkout exact source'
[ "$(git -C "$work/source" rev-parse HEAD)" = "$sha" ] || fail 'cloned source SHA mismatch'
for manifest in workspace.blood examples/support-triage/compat/package.blood site/native/package.blood; do
    awk -v v="$version" '/^[[:space:]]*toolchain:/ {n++; line=$0; sub(/^[[:space:]]*/, "", line); sub(/[[:space:]]*$/, "", line); sub(/,$/, "", line); if (line != "toolchain: \"" v "\"") bad=1} END {exit !(n==1 && !bad)}' "$work/source/$manifest" || fail "unexpected toolchain pin in $manifest"
done
printf 'phase=%s\nsource=%s\ntree=%s\ntarget=%s\ncompiler=%s\narchive_sha256=%s\nrun_id=%s\nrun_attempt=%s\n' "$phase" "$sha" "$(git -C "$work/source" rev-parse 'HEAD^{tree}')" "$target" "$reported" "$expected" "$run_id" "$attempt" >"$output/inputs.txt"
failed=0
run() {
    name=$1; shift
    rc=0
    "$@" >"$output/$name.log" 2>&1 || rc=$?
    printf '%s exit=%s\n' "$name" "$rc" >>"$output/status.txt"
    [ "$rc" -eq 0 ] || failed=1
}
cd "$work/source"
run authorities-http sh "$tools/check-official-compiler-locks.sh" --compiler "$version" --set http \
    package.lock examples/support-triage/compat/package.lock examples/support-triage/typed-http/native-oracle/package.lock
run authorities-docs sh "$tools/check-official-compiler-locks.sh" --compiler "$version" --set docs site/native/package.lock
[ "$failed" -eq 0 ] || fail "a tracked package lock failed authority checks; logs retained at $output"
run consumer sh "$tools/qualify-migrated-consumer.sh" "$BLOOD" "$work/source" "$sha"
run oracle-install sh "$work/source/examples/support-triage/typed-http/native-oracle/install-validator.sh" "$work/jsonschema"
JSONSCHEMA=$work/jsonschema
export JSONSCHEMA
# The replay uses real native checks, never a caller-selected abbreviated filter.
compat=$work/source/examples/support-triage/compat
mkdir "$output/core"
BLOODAPI_CORE_EVIDENCE_DIR=$output/core
export BLOODAPI_CORE_EVIDENCE_DIR
cp "$compat/package.lock" "$work/compat.lock"
run compat-fetch sh -c 'cd "$1" && "$2" pkg fetch' sh "$compat" "$BLOOD"
cmp -s "$work/compat.lock" "$compat/package.lock" || { echo 'compat lock changed' >>"$output/status.txt"; failed=1; }
run replay sh -c 'cd "$1" && sh qualify.sh --replay ""' sh "$compat"
run typed sh -c 'cd "$1" && sh qualify.sh --replay typed_probe' sh "$compat"
[ -s "$output/core/comparison.txt" ] || { echo 'missing core comparison trace' >>"$output/status.txt"; failed=1; }
# Keep all failures and observations for independent baseline/candidate review.
# In particular, a legacy public SSE negative control is not silently relabeled.
awk '/^FAIL / || /UNQUALIFIED/ { print }' "$output/replay.log" >"$output/replay-findings.txt"
awk '/^FAIL / || /UNQUALIFIED/ { print }' "$output/typed.log" >"$output/typed-findings.txt"
if [ -s "$output/replay-findings.txt" ] || [ -s "$output/typed-findings.txt" ]; then printf '%s\n' 'replay observations require explicit comparison and disposition' >>"$output/status.txt"; failed=1; fi
cp package.lock "$work/root.lock"
run root-fetch "$BLOOD" pkg fetch
run private-c06 "$BLOOD" --frozen test -k 'private unix pull witness' -k 'cooperative export delivers progress before gated completion on private unix' -k 'pull head preserves no-store'
# A zero-test filter is not evidence. These are scoped native oracles, not the
# protected real-issuer ingress gate, which must be run separately on Ubuntu.
grep -Eq '^ok listed=0 picked=3 executed=3 passed=3 failed=0 skipped=0 refused=0$' "$output/private-c06.log" || { echo 'private-c06 did not execute all three expected oracles' >>"$output/status.txt"; failed=1; }
cmp -s "$work/root.lock" package.lock || { echo 'root lock changed' >>"$output/status.txt"; failed=1; }
site=$work/source/site/native
cp "$site/package.lock" "$work/site.lock"
run docs-fetch sh -c 'cd "$1" && "$2" pkg fetch' sh "$site" "$BLOOD"
run docs-test sh -c 'cd "$1" && "$2" --frozen test -k "guide Markdown" -k "search text"' sh "$site" "$BLOOD"
run docs-check sh -c 'cd "$1" && "$2" --frozen check' sh "$site" "$BLOOD"
if wasm_ld=$(command -v wasm-ld); then
    run docs-build env BLOOD_WASM_LD="$wasm_ld" sh "$site/build.sh" "$work/site-output"
else
    echo 'wasm-ld unavailable for docs build' >>"$output/status.txt"
    failed=1
fi
cmp -s "$work/site.lock" "$site/package.lock" || { echo 'docs lock changed' >>"$output/status.txt"; failed=1; }
clean_source || { echo 'source changed during phase' >>"$output/status.txt"; failed=1; }
clone_status=$(git --no-optional-locks -C "$work/source" status --porcelain --untracked-files=all) ||
    fail 'cannot inspect isolated source after the phase'
[ -z "$clone_status" ] || { echo 'isolated source changed during phase' >>"$output/status.txt"; failed=1; }
[ "$failed" -eq 0 ] || fail "phase has failures or observations requiring review; raw logs retained at $output"
printf '%s\n' 'Native phase completed; not qualification. Compare independent phases and run protected gates.'
PHASE
