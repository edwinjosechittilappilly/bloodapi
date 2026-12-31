#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
if [ "${1-}" != --replay ]; then
    archive=
    if [ "${1-}" = --archive ]; then
        [ "$#" -ge 2 ] || { echo 'Missing archive path' >&2; exit 2; }
        archive=$2; shift 2
    fi
    case_filter=
    if [ "${1-}" = --case ]; then
        [ "$#" -ge 2 ] || { echo 'Missing case name' >&2; exit 2; }
        case_filter=$2; shift 2
    fi
    [ "$#" -eq 0 ] || { echo "Usage: sh $0 [--archive ARCHIVE] [--case NAME]" >&2; exit 2; }
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-preflight.XXXXXXXX")
    child=
    cleanup_preflight() {
        trap - EXIT HUP INT TERM
        if [ -n "$child" ]; then
            kill -TERM "$child" 2>/dev/null || :
            wait "$child" 2>/dev/null || :
        fi
        rm -rf "$tmp"
    }
    trap cleanup_preflight EXIT
    trap 'exit 1' HUP INT TERM
    if [ -z "$archive" ]; then
        name=$(sh "$root/tools/blood-candidate.sh" name)
        tag=$(sh "$root/tools/blood-candidate.sh" tag)
        curl --fail --silent --show-error --location --connect-timeout 15 --max-time 180 \
            "https://github.com/anomalyco/blood/releases/download/$tag/$name" -o "$tmp/$name"
        archive=$tmp/$name
    fi
    printf 'not a Blood archive\n' > "$tmp/bad.tar.gz"
    reject() {
        expected=$1; shift
        if "$@" >"$tmp/out" 2>"$tmp/err" || [ -s "$tmp/out" ] || ! grep -Fq "$expected" "$tmp/err"; then
            echo 'expected refusal before compiler execution' >&2
            cat "$tmp/out" "$tmp/err" >&2
            exit 1
        fi
        cat "$tmp/err"
    }
    reject 'SHA-256 mismatch' sh "$here/toolchain.sh" --archive "$tmp/bad.tar.gz"
    reject 'clear ambient Blood settings first' env BLOOD_TOOLCHAIN=0.0.24 sh "$here/toolchain.sh" --archive "$archive"
    uname -a
    clang --version | sed -n '1p'
    status=0
    sh "$here/toolchain.sh" --archive "$archive" -- sh "$here/qualify.sh" --replay "$case_filter" & child=$!
    wait "$child" || status=$?
    child=
    exit "$status"
fi
shift
[ "$#" -eq 1 ] || exit 2
case_filter=$1
: "${BLOOD:?run through toolchain.sh}"
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-replay.XXXXXXXX")
worker=
watchdog=
stop_tree() {
    [ -n "$1" ] || return 0
    members=$(ps -A -o pid= -o ppid= | awk -v root="$1" '
        { p[NR]=$1; parent[NR]=$2 }
        END { found[root]=1; for (n=0;n<NR;n++) { changed=0; for (i=1;i<=NR;i++)
            if ((parent[i] in found) && !(p[i] in found)) { found[p[i]]=1; changed=1 }
            if (!changed) break } for (id in found) print id }')
    kill -TERM $members 2>/dev/null || :
    kill -KILL $members 2>/dev/null || :
}
cleanup() {
    trap - EXIT HUP INT TERM
    [ -z "$watchdog" ] || { stop_tree "$watchdog"; wait "$watchdog" 2>/dev/null || :; }
    if [ -n "$worker" ]; then stop_tree "$worker"; wait "$worker" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
run_timed() {
    seconds=$1; shift
    rm -f "$work/timed-out"
    mkdir -p "$work/tool" || return
    TMPDIR="$work/tool" "$@" & worker=$!
    (sleep "$seconds"; if kill -0 "$worker" 2>/dev/null; then
        : > "$work/timed-out"; stop_tree "$worker"
    fi) & watchdog=$!
    code=0
    wait "$worker" || code=$?
    worker=
    stop_tree "$watchdog"
    wait "$watchdog" 2>/dev/null || :
    watchdog=
    rm -rf "$work/tool"
    if [ -f "$work/timed-out" ]; then echo "FAIL timed out after ${seconds}s: $*" >&2; return 1; fi
    return "$code"
}
stage_workspace() {
    dest=$1; example=${2-}
    mkdir -p "$dest" || return
    cp "$root/package.blood" "$root/package.lock" "$dest/" || return
    cp -R "$root/src" "$dest/src" || return
    if [ -z "$example" ]; then cp "$root/workspace.blood" "$dest/workspace.blood"; return; fi
    sed "s|members: \[\"\.\"\]|members: [\".\", \"$example\"]|" "$root/workspace.blood" > "$dest/workspace.blood" || return
    mkdir -p "$dest/$example" || return
    for file in "$root/$example/"*.blood; do
        [ "${file##*/}" = package.blood ] || cp "$file" "$dest/$example/" || return
    done
    awk '
        /^[[:space:]]*toolchain:/ { next }
        /^[[:space:]]*grants: \[/ { in_grants=1; next }
        in_grants { if ($0 ~ /^[[:space:]]*\]/) in_grants=0; next }
        /Dep \{ name: "bloodapi", source: \.Git \{/ {
            if (sub(/source: \.Git \{[^}]*\}, /, "") != 1) exit 1
            count++
        }
        { print }
        END { if (count != 1) exit 1 }
    ' "$root/$example/package.blood" > "$dest/$example/package.blood"
}
build_example() {
    dest=$1; example=$2; entry=$3
    stage_workspace "$dest" "$example" || return
    (cd "$dest" && "$BLOOD" --frozen pkg fetch && "$BLOOD" --frozen build "$entry" -o "$dest/triage")
}
fixture() {
    name=$1; dir=$work/$name; mkdir "$dir"
    "$BLOOD" --frozen build "triage_${name}.main" -o "$dir/listener" || return
    run_timed 150 "$BLOOD" --frozen run "triage_${name}_check.main" -- "$dir/listener"
}
stream() {
    dir=$work/stream; mkdir "$dir"
    "$BLOOD" --frozen build triage_stream.main -o "$dir/listener" || return
    "$BLOOD" --frozen build triage_stream_native.main -o "$dir/observer" || return
    run_timed 75 sh "$here/sse_replay.sh" "$dir/listener" "$dir/observer"
}
live_core() {
    dir=$work/live-core; mkdir "$dir"
    "$BLOOD" --frozen build triage_core_check.main -o "$dir/observer" || return
    build_example "$dir/typed" examples/support-triage/typed-http support_triage.main || return
    build_example "$dir/hello" examples/hello-ticket hello_ticket.main || return
    (cd "$dir/hello" && "$BLOOD" --frozen build hello_ticket.client.main -o "$dir/client") || return
    run_timed 150 sh "$here/core_check.sh" "$dir/observer" "$dir/typed/triage" "$dir/hello/triage" "$dir/client"
}
problem() {
    dir=$work/problem; mkdir "$dir"
    build_example "$dir/typed" examples/support-triage/typed-http support_triage.main || return
    "$BLOOD" --frozen build triage_problem_check.main -o "$dir/observer" || return
    run_timed 45 sh "$here/problem_check.sh" "$dir/typed/triage" "$dir/observer"
}
lifecycle() {
    dir=$work/lifecycle; mkdir "$dir"
    build_example "$dir/app" examples/support-triage/lifecycle support_lifecycle.main || return
    run_timed 150 "$BLOOD" --frozen run triage_lifecycle_check.main -- "$dir/app/triage"
}
core_package() {
    dir=$work/core; stage_workspace "$dir" || return
    (cd "$dir" && "$BLOOD" --frozen pkg fetch && "$BLOOD" --frozen test)
}
status=0
matched=0
case_run() {
    label=$1; shift
    [ -z "$case_filter" ] || [ "$case_filter" = "$label" ] || return 0
    matched=1
    printf '\n--- %s ---\n' "$label"
    if "$@"; then printf 'PASS harness %s\n' "$label"; else
        echo "FAIL harness $label" >&2; status=1
    fi
}
case_run typed_probe fixture typed
case_run contract_probe fixture contract
case_run admission_probe fixture admission
case_run receive_limits_probe fixture receive_limits
case_run registration_probe fixture registration
case_run stream_probe stream
case_run core_probe live_core
case_run problem_probe problem
case_run lifecycle_probe lifecycle
case_run core_package_probe core_package
[ "$matched" -eq 1 ] || { echo "Unknown case: $case_filter" >&2; exit 2; }
exit "$status"
