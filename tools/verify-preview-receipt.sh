#!/bin/sh
# Verify a historical qualification result. This does not check the current
# trunk tip or authorize any tag or release write.
set -eu
export LC_ALL=C
fail() { printf 'preview receipt: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 3 ] || fail 'expected FULL_SHA RUN_ID RUN_ATTEMPT'
sha=$1 run_id=$2 attempt=$3
case "$sha" in ''|*[!0-9a-f]*) fail 'expected full lowercase SHA' ;; esac
[ "${#sha}" -eq 40 ] || fail 'expected full lowercase SHA'
# GitHub IDs are JSON numbers. Keep argument comparisons exact in jq.
for id in "$run_id" "$attempt"; do
    case "$id" in ''|0*|*[!0-9]*) fail 'invalid run ID or attempt' ;; esac
    [ "${#id}" -le 15 ] || fail 'invalid run ID or attempt'
done
jq -ne '(310.0000000000000000001 | tostring) == "310.0000000000000000001"' >/dev/null 2>&1 ||
    fail 'jq with exact decimal JSON parsing is required'
repo=edwinjosechittilappilly/bloodapi
path=.github/workflows/preview-consumer.yml
origin="repos/$repo/actions"
route="$origin/runs/$run_id/attempts/$attempt"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/preview-receipt.XXXXXXXX") || fail 'cannot stage API responses'
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
api() { gh api --hostname github.com "$1"; }
# jq's object decoder keeps only the last value for a repeated key. Check
# path entries in its streaming decoder before trusting any decoded object.
unique_members() {
    jq -ne --stream '
        reduce inputs as $entry ({depth:0, seen:{}};
            ($entry[0] | length) as $depth |
            if ($entry | length) == 1 then .depth = ([0, $depth - 2] | max)
            else .depth as $open |
                reduce range($open + 1; $depth + 1) as $i (.;
                    ($entry[0][0:$i] | tojson) as $path |
                    if .seen[$path] then error("duplicate JSON key") else .seen[$path] = true end
                ) | .depth = ([0, $depth - 1] | max)
            end
        ) | true
    ' "$1" >/dev/null 2>&1
}
api "$origin/workflows/preview-consumer.yml" >"$scratch/workflow" || fail 'cannot read workflow identity'
unique_members "$scratch/workflow" || fail 'malformed workflow identity JSON'
workflow_id=$(jq -ser --arg path "$path" '
    select(length == 1) | .[0] | select(.path == $path) | .id |
    select(type == "number" and (tostring | test("^[1-9][0-9]{0,14}$")))
' "$scratch/workflow") || fail 'unrecognized qualification workflow'
api "$route" >"$scratch/run" || fail 'cannot read qualification run attempt'
unique_members "$scratch/run" || fail 'malformed qualification run JSON'
jq -se \
    --arg repo "$repo" --arg path "$path" --arg sha "$sha" \
    --argjson workflow "$workflow_id" --argjson id "$run_id" --argjson attempt "$attempt" '
    def exact_id: type == "number" and (tostring | test("^[1-9][0-9]{0,14}$"));
    length == 1 and (.[0] |
        all([.id, .run_attempt, .workflow_id][]; exact_id) and
        .id == $id and .run_attempt == $attempt and .workflow_id == $workflow and .path == $path and
        .repository.full_name == $repo and .head_repository.full_name == $repo and
        .event == "workflow_dispatch" and .head_branch == "trunk" and .head_sha == $sha and
        .status == "completed" and .conclusion == "success" and
        (.referenced_workflows | length == 1 and (.[0] |
            .path == ($repo + "/.github/workflows/blood-qualification.yml@" + $sha) and
            .ref == "refs/heads/trunk" and .sha == $sha)))
' "$scratch/run" >/dev/null || fail 'run attempt does not qualify that source'
api "$route/jobs?per_page=100" >"$scratch/jobs" || fail 'cannot read qualification jobs for exact attempt'
unique_members "$scratch/jobs" || fail 'malformed qualification jobs JSON'
jq -se --arg sha "$sha" --argjson id "$run_id" --argjson attempt "$attempt" '
    def exact_id: type == "number" and (tostring | test("^[1-9][0-9]{0,14}$"));
    ["Confirm exact preview candidate", "consumer (macos-15)", "consumer (ubuntu-24.04)",
     "Qualify native preview docs", "replay / Classify candidate replay inputs",
     "replay / Replay (macos-15)", "replay / Replay (ubuntu-24.04)",
     "Qualify exact source preview"] as $required |
    length == 1 and (.[0] |
        (.total_count | exact_id) and .total_count == ($required | length) and
        (.jobs | type == "array" and
            (map(.name) | sort) == ($required | sort) and
            (map(.id) | unique | length) == ($required | length) and
            all(.[]; all([.id, .run_id, .run_attempt][]; exact_id) and
                .run_id == $id and .run_attempt == $attempt and .head_sha == $sha and .head_branch == "trunk" and
                .status == "completed" and .conclusion == "success")))
' "$scratch/jobs" >/dev/null || fail 'required qualification jobs did not all succeed in that attempt'
jq -n --arg sha "$sha" --arg run_id "$run_id" --arg attempt "$attempt" \
    --arg url "https://github.com/$repo/actions/runs/$run_id/attempts/$attempt" \
    '{sha:$sha, run_id:$run_id, run_attempt:$attempt, url:$url}'
