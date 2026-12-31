#!/bin/sh
# Rehearse the exact 0.0.26 migration without changing the 0.0.25 release pin.
set -eu
fail() { printf 'candidate comparison: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 3 ] || fail 'usage: compare-blood-026.sh ABSOLUTE_EVIDENCE_DIR ACTIVE_ARCHIVE CANDIDATE_ARCHIVE'
case "$1" in /*) ;; *) fail 'evidence directory must be absolute' ;; esac
absolute() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "$PWD" "$1" ;; esac; }
tools=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
launcher=$(pwd -P)
active=$(absolute "$2")
candidate=$(absolute "$3")
exec env -i PATH="$PATH" LC_ALL=C TZ=UTC /bin/sh -eu -s -- "$tools" "$launcher" "$1" "$active" "$candidate" <<'COMPARE'
fail() { printf 'candidate comparison: %s\n' "$*" >&2; exit 1; }
tools=$1 launcher=$2 output=$3 active_archive=$4 candidate_archive=$5
root=$(git -C "$launcher" rev-parse --show-toplevel) || fail 'run from the source checkout'
root=$(CDPATH= cd -- "$root" && pwd -P)
[ "$(git -C "$root" rev-parse --is-shallow-repository)" = false ] ||
    fail 'a complete Git checkout is required for the independent consumer'
parent=$(CDPATH= cd -- "$(dirname -- "$output")" && pwd -P) || fail 'evidence parent must exist'
output=$parent/${output##*/}
case "$output/" in "$root/"*) fail 'evidence must be outside the source checkout' ;; esac
source_sha=$(git -C "$root" rev-parse HEAD)
source_clean() {
    [ "$(git -C "$root" rev-parse HEAD)" = "$source_sha" ] || return 1
    state=$(git --no-optional-locks -C "$root" status --porcelain --untracked-files=all) || return 1
    [ -z "$state" ]
}
source_clean || fail 'source checkout must be clean'
[ "$(/bin/sh "$root/tools/blood-candidate.sh" tag)" = v0.0.25 ] || fail 'active pin is not 0.0.25'
wasm_ld=$(command -v wasm-ld) || fail 'wasm-ld is required for strict docs'
umask 077
mkdir "$output" || fail 'evidence directory must not exist'
work=$(mktemp -d /tmp/bap026.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/home"
export HOME="$work/home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
mkdir "$output/baseline" "$output/candidate" "$output/rollback" "$work/active-compiler"
cp "$active_archive" "$work/active.tar.gz"
/bin/sh "$root/tools/blood-candidate.sh" verify "$work/active.tar.gz" >"$output/active-archive.txt" || fail 'active archive verification failed'
cat "$output/active-archive.txt"
tar -xzf "$work/active.tar.gz" -C "$work/active-compiler"
rm -f "$work/active.tar.gz"
# Reuse one verified oracle across the three phase caches.
JSONSCHEMA=$work/jsonschema
/bin/sh "$root/examples/support-triage/typed-http/native-oracle/install-validator.sh" "$JSONSCHEMA" \
    >"$output/schema-oracle.log" 2>&1 || fail 'could not install the pinned schema oracle'
export JSONSCHEMA

clone_source() {
    git clone -q --no-local --no-checkout "$root" "$1" &&
        git -C "$1" checkout -q --detach "$source_sha" &&
        [ "$(git -C "$1" rev-parse HEAD)" = "$source_sha" ]
}

run_phase() (
    source=$1 compiler=$2 phase=$3 pin=$4 mode=$5
    evidence=$output/$phase
    tmp=$work/$phase
    mkdir -p "$tmp/tmp" "$tmp/groups" "$tmp/ingress" "$evidence/core" || exit 1
    export TMPDIR="$tmp/tmp" BLOOD="$compiler/blood" BLOOD_STD_STORE="$compiler/std-store" \
        BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0 BLOOD_PKG_OFFICIAL_REPO=https://github.com/anomalyco/blood.git \
        BLOOD_PKG_CACHE="$tmp/packages" BLOOD_CACHE_DIR="$tmp/cache" BLOOD_WASM_LD="$wasm_ld" \
        BLOODAPI_GROUP_REGISTRY="$tmp/groups" BLOODAPI_INGRESS_DIR="$tmp/ingress" \
        BLOODAPI_CORE_EVIDENCE_DIR="$evidence/core"
    [ -x "$BLOOD" ] && [ -f "$BLOOD_STD_STORE/sysroot.k2" ] || exit 1
    reported=$("$BLOOD" --version) || exit 1
    case "$reported" in "blood $pin"|"blood $pin "*) ;; *) exit 1 ;; esac
    printf '%s\n' "$reported" >"$evidence/compiler.txt"
    if [ "$phase" = candidate ]; then
        for package in examples/support-triage/compat examples/support-triage/typed-http/native-oracle site/native site/native/search-wasm; do
            for manifest in package.blood workspace.blood; do
                file=$source/$package/$manifest
                [ -f "$file" ] || continue
                sed 's/toolchain: "0\.0\.25"/toolchain: "0.0.26"/' "$file" >"$tmp/manifest" || exit 1
                mv "$tmp/manifest" "$file" || exit 1
            done
            # The isolated WASM scorer has no package dependencies to resolve.
            [ "$package" != site/native/search-wasm ] || continue
            (cd "$source/$package" && "$BLOOD" pkg update) >>"$evidence/nested-migration.log" 2>&1 || exit 1
            /bin/sh "$tools/check-official-compiler-locks.sh" "$source/$package/package.lock" \
                >>"$evidence/nested-migration.log" 2>&1 || exit 1
        done
        git -C "$source" diff --no-ext-diff >"$evidence/migration.diff" || exit 1
    fi
    failed=0
    compat=$source/examples/support-triage/compat
    cp "$compat/package.lock" "$tmp/compat.lock" || exit 1
    (
        cd "$compat" && "$BLOOD" pkg fetch && cmp -s "$tmp/compat.lock" package.lock &&
        "$BLOOD" --frozen pkg fetch && /bin/sh qualify.sh --replay "$mode"
    ) >"$evidence/wire.log" 2>&1 || failed=1
    if [ "$phase" != rollback ]; then
        /bin/sh "$compat/supervisor-negative-check.sh" >"$evidence/supervisor.log" 2>&1 || failed=1
    fi
    [ -s "$evidence/core/comparison.txt" ] || failed=1
    # Preserve actual typed HTTP outcomes even when the observation harness exits zero.
    awk '
        /^--- [a-z_]+ ---$/ { typed = ($2 == "typed_probe") }
        /^FAIL / || /UNQUALIFIED/ { print }
        typed && /^[^:]+: status=[0-9][0-9][0-9] body=/ {
            sub(/ body=.*/, ""); print
        }
        typed && (/^parser refusal: / || /^first request on accepted socket during drain: /) {
            sub(/ hex=.*/, ""); sub(/\r$/, ""); print
        }
        typed && / service entries: / { print }
    ' "$evidence/wire.log" >"$evidence/wire-findings.txt"
    [ "$phase" != rollback ] || exit "$failed"
    site=$source/site/native
    (
        cd "$site" && "$BLOOD" pkg fetch &&
        "$BLOOD" --frozen test -k 'guide Markdown' -k 'search text' && "$BLOOD" --frozen check &&
        /bin/sh build.sh "$tmp/site"
    ) >"$evidence/docs.log" 2>&1 || failed=1
    if [ "$phase" = candidate ]; then
        # Commit only changes to tracked inputs in this disposable checkout.
        git -C "$source" diff --no-ext-diff --check || exit 1
        git -C "$source" diff --name-only -z >"$tmp/migrated-paths" || exit 1
        git -C "$source" update-index --remove -z --stdin <"$tmp/migrated-paths" || exit 1
        tree=$(git -C "$source" write-tree) || exit 1
        snapshot=$(git -C "$source" -c user.name='BloodAPI rehearsal' -c user.email='rehearsal@localhost' \
            commit-tree "$tree" -p "$source_sha" -m 'Isolated Blood 0.0.26 migration snapshot') || exit 1
        git -C "$source" update-ref refs/heads/rehearsal "$snapshot" || exit 1
    else
        snapshot=$source_sha
    fi
    /bin/sh "$tools/qualify-migrated-consumer.sh" "$BLOOD" "$source" "$snapshot" >"$evidence/consumer.log" 2>&1 || failed=1
    exit "$failed"
)

clone_source "$work/baseline-source" || fail 'baseline checkout failed'
if ! run_phase "$work/baseline-source" "$work/active-compiler" baseline 0.0.25 ''; then
    fail 'active baseline failed; no comparison is possible (see baseline logs)'
fi

candidate_status=0
(cd "$root" && /bin/sh "$tools/replay-blood-026.sh" --stage "$work/migrated" "$candidate_archive") \
    >"$output/candidate/migration.log" 2>&1 || candidate_status=1
[ -s "$work/migrated/verified-source" ] || fail 'candidate migration did not produce verified source; no complete receipt'
[ "$(sed -n '1p' "$work/migrated/verified-source")" = "$source_sha" ] || fail 'verified candidate source does not match baseline; no complete receipt'
if [ "$candidate_status" -eq 0 ]; then
    run_phase "$work/migrated/checkout" "$work/migrated/toolchain" candidate 0.0.26 '' || candidate_status=1
fi

clone_source "$work/rollback-source" || fail 'rollback checkout failed'
run_phase "$work/rollback-source" "$work/active-compiler" rollback 0.0.25 core_probe || fail 'untouched active-pin rollback probe failed'
cmp -s "$output/baseline/core/comparison.txt" "$output/rollback/core/comparison.txt" || fail 'rollback wire differs from its baseline'
source_clean || fail 'source checkout or release pin changed while rehearsing'
printf 'PASS untouched 0.0.25 rollback wire on %s\n' "$source_sha"
if [ "$candidate_status" -eq 0 ]; then
    cmp -s "$output/baseline/core/comparison.txt" "$output/candidate/core/comparison.txt" || candidate_status=1
    cmp -s "$output/baseline/wire-findings.txt" "$output/candidate/wire-findings.txt" || candidate_status=1
    if grep -Fq 'http.ParamValue' "$output/candidate/migration.log"; then
        printf 'Candidate migration has an unresolved http.ParamValue advisory\n' >"$output/candidate/disposition.txt"
        candidate_status=1
    fi
fi
result=qualified
[ "$candidate_status" -eq 0 ] || result=unqualified
host=$(uname -s):$(uname -m)
case "$host" in Linux:x86_64) target=linux-x86_64 ;; Darwin:arm64) target=macos-arm64 ;; *) fail 'unsupported host' ;; esac
upstream=$(sed -n '2p' "$work/migrated/verified-source")
digest=$(sed -n '3p' "$work/migrated/verified-source")
jq -n --arg result "$result" --arg sha "$source_sha" --arg target "$target" --arg upstream "$upstream" \
    --arg digest "sha256:$digest" '{source_sha:$sha, target:$target, candidate_sha:$upstream, digest:$digest, result:$result}' >"$output/host.json"
printf 'Candidate comparison: %s; evidence in %s\n' "$result" "$output"
exit "$candidate_status"
COMPARE
