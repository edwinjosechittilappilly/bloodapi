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
    if ! clang_version=$(clang --version); then
        echo 'Clang preflight failed' >&2
        exit 1
    fi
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
    printf '%s\n' "$clang_version" | sed -n '1p'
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
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$worker" ]; then
        kill -TERM "$worker" 2>/dev/null || :
        wait "$worker" 2>/dev/null || :
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
run_timed() {
    seconds=$1; shift
    mkdir -p "$work/tool" || return
    TMPDIR="$work/tool" BLOODAPI_SUPERVISOR_GRACE=0.25 /usr/bin/perl "$here/supervise.pl" "$seconds" "$@" & worker=$!
    code=0
    wait "$worker" || code=$?
    worker=
    rm -rf "$work/tool"
    return "$code"
}
stage_workspace() {
    dest=$1; example=${2-}
    mkdir -p "$dest" || return
    cp "$root/package.blood" "$root/package.lock" "$dest/" || return
    cp -R "$root/src" "$dest/src" || return
    prompt_revisions=examples/support-triage/auth-edge/prompt-revisions
    mkdir -p "$dest/$prompt_revisions" || return
    cp "$root/$prompt_revisions/triage-1.template" "$root/$prompt_revisions/triage-1.schema.json" "$dest/$prompt_revisions/" || return
    if [ -z "$example" ]; then cp "$root/workspace.blood" "$dest/workspace.blood"; return; fi
    sed "s|members: \[\"\.\"\]|members: [\".\", \"$example\"]|" "$root/workspace.blood" > "$dest/workspace.blood" || return
    if [ "$example" = examples/hello-ticket ]; then
        sed '/Grant { via: \["http", "tls"\]/d' "$dest/workspace.blood" > "$dest/workspace.new" || return
        mv "$dest/workspace.new" "$dest/workspace.blood" || return
    fi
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
    if [ "$example" = examples/hello-ticket ]; then
        (cd "$dest" && run_timed 180 "$BLOOD" pkg update) || return
    fi
    (cd "$dest" && run_timed 180 "$BLOOD" --frozen pkg fetch && "$BLOOD" --frozen build "$entry" -o "$dest/triage")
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
isolated_export() {
    run_timed 75 sh "$here/isolated_deadline.sh" || return
    log=$work/isolated-failure.log
    failure=0
    run_timed 75 env BLOODAPI_INJECT_FAILURE=1 sh "$here/isolated_deadline.sh" >"$log" 2>&1 || failure=$?
    cat "$log"
    [ "$failure" -eq 1 ] && grep -Fxq 'PASS injected failure cleanup: group absent and no late effect' "$log"
}
core_package() {
    dir=$work/core; stage_workspace "$dir" || return
    (cd "$dir" && run_timed 180 "$BLOOD" --frozen pkg fetch && "$BLOOD" --frozen test)
}
status=0
matched=0
case_run() {
    label=$1; shift
    [ -z "$case_filter" ] || [ "$case_filter" = "$label" ] || return 0
    matched=1
    printf '\n--- %s ---\n' "$label"
    started=$(date +%s)
    if "$@"; then printf 'PASS harness %s\n' "$label"; else
        echo "FAIL harness $label" >&2; status=1
    fi
    finished=$(date +%s)
    printf 'TIME %s %ss\n' "$label" "$((finished - started))"
}
case_run typed_probe fixture typed
case_run contract_probe fixture contract
case_run admission_probe fixture admission
case_run receive_limits_probe fixture receive_limits
case_run registration_probe fixture registration
case_run stream_probe stream
if [ "$case_filter" = stream_cancel_probe ]; then
    case_run stream_cancel_probe run_timed 75 sh "$here/sse_producer.sh" --held-orphan
fi
case_run core_probe live_core
case_run quota_probe run_timed 80 sh "$here/../quota/replay.sh"
case_run problem_probe problem
case_run lifecycle_probe lifecycle
case_run isolated_export_probe isolated_export
case_run decision_probe run_timed 60 sh "$here/../typed-decisions/replay.sh"
case_run core_package_probe core_package
[ "$matched" -eq 1 ] || { echo "Unknown case: $case_filter" >&2; exit 2; }
exit "$status"
