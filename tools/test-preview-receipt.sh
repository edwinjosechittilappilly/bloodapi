#!/bin/sh
# Exercise only the read boundary. The shim accepts the three documented GETs.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FIXTURES=$(mktemp -d "${TMPDIR:-/tmp}/preview-receipt.XXXXXXXX")
trap 'rm -rf "$FIXTURES"' EXIT
trap 'exit 1' HUP INT TERM
export FIXTURES
mkdir "$FIXTURES/bin"
cat >"$FIXTURES/bin/gh" <<'GH'
#!/bin/sh
set -eu
[ "$#" -eq 4 ] && [ "$1:$2:$3" = 'api:--hostname:github.com' ] || exit 11
printf '%s\n' "$4" >>"$FIXTURES/calls"
case "$4" in
    repos/edwinjosechittilappilly/bloodapi/actions/workflows/preview-consumer.yml) cat "$FIXTURES/workflow" ;;
    repos/edwinjosechittilappilly/bloodapi/actions/runs/310/attempts/1)
        cat "$FIXTURES/run"; [ ! -f "$FIXTURES/api-failed" ] ;;
    'repos/edwinjosechittilappilly/bloodapi/actions/runs/310/attempts/1/jobs?per_page=100') cat "$FIXTURES/jobs" ;;
    *) exit 12 ;;
esac
GH
chmod +x "$FIXTURES/bin/gh"
export PATH="$FIXTURES/bin:$PATH"
sha=0123456789abcdef0123456789abcdef01234567
repo=edwinjosechittilappilly/bloodapi
printf '%s\n' '{"id":409,"path":".github/workflows/preview-consumer.yml"}' >"$FIXTURES/workflow.clean"
jq -n --arg repo "$repo" --arg sha "$sha" '{id:310,run_attempt:1,workflow_id:409,path:".github/workflows/preview-consumer.yml",repository:{full_name:$repo},head_repository:{full_name:$repo},event:"workflow_dispatch",head_branch:"trunk",head_sha:$sha,status:"completed",conclusion:"success",referenced_workflows:[{path:($repo+"/.github/workflows/blood-qualification.yml@"+$sha),ref:"refs/heads/trunk",sha:$sha}]}' >"$FIXTURES/run.clean"
jq -n --arg sha "$sha" '["Confirm exact preview candidate","Qualify native preview docs","Qualify exact source preview","consumer (ubuntu-24.04)","consumer (macos-15)","replay / Classify candidate replay inputs","replay / Replay (ubuntu-24.04)","replay / Replay (macos-15)"] | to_entries | {total_count:length,jobs:map({id:(.key+10),name:.value,head_sha:$sha,head_branch:"trunk",run_id:310,run_attempt:1,status:"completed",conclusion:"success"})}' >"$FIXTURES/jobs.clean"
reset() {
    rm -f "$FIXTURES/api-failed"
    for fixture in workflow run jobs; do cp "$FIXTURES/$fixture.clean" "$FIXTURES/$fixture"; done
    : >"$FIXTURES/calls"
}
verify() { /bin/sh "$here/verify-preview-receipt.sh" "$@"; }
refuse() {
    label=$1 expected=$2; shift 2
    if verify "$@" >"$FIXTURES/out" 2>"$FIXTURES/err" || [ -s "$FIXTURES/out" ] || ! grep -Fq "$expected" "$FIXTURES/err"; then
        printf 'FAIL: %s\n' "$label" >&2
        exit 1
    fi
    printf 'PASS: %s\n' "$label"
}
change() {
    target=$1 edit=$2
    jq "$edit" "$FIXTURES/$target.clean" >"$FIXTURES/$target"
}
reset
verify "$sha" 310 1 | jq -e --arg sha "$sha" --arg repo "$repo" '. == {sha:$sha,run_id:"310",run_attempt:"1",url:("https://github.com/"+$repo+"/actions/runs/310/attempts/1")}' >/dev/null
[ "$(wc -l <"$FIXTURES/calls" | tr -d ' ')" -eq 3 ]
printf 'PASS: qualifying attempt and all eight jobs verified read-only\n'
reset
refuse 'malformed SHA before API' 'expected full lowercase SHA' trunk 310 1
refuse 'leading zero attempt before API' 'invalid run ID or attempt' "$sha" 310 01
refuse 'oversized ID before API' 'invalid run ID or attempt' "$sha" 9999999999999999 1
[ ! -s "$FIXTURES/calls" ]
for filter in '.run_attempt=2' '.workflow_id=410' '.path=".github/workflows/other.yml"' '.event="pull_request"' '.head_branch="topic"' '.head_sha="other"' '.repository.full_name="other/bloodapi"' '.head_repository.full_name="fork/bloodapi"' '.conclusion="failure"' '.referenced_workflows[0].sha="other"' '.referenced_workflows[0].ref="refs/heads/topic"' '.referenced_workflows[0].path="other.yml"'; do
    reset
    change run "$filter"
    refuse "unqualified run: $filter" 'run attempt does not qualify' "$sha" 310 1
    [ "$(wc -l <"$FIXTURES/calls" | tr -d ' ')" -eq 2 ]
done
for filter in '.jobs[0].conclusion="skipped"' '.jobs[3].status="in_progress"' '.jobs[5].head_sha="other"' '.jobs[5].run_attempt=2' '.jobs[5].run_id=311' '.jobs[2]=.jobs[1]' '.jobs[2].id=.jobs[1].id' '.jobs|=map(select(.name!="Qualify exact source preview"))' '.total_count=9' '.jobs[7].name="Deploy documentation"'; do
    reset
    change jobs "$filter"
    refuse "unqualified jobs: $filter" 'required qualification jobs' "$sha" 310 1
done
reset
cat "$FIXTURES/workflow.clean" "$FIXTURES/workflow.clean" >"$FIXTURES/workflow"
refuse 'multiple workflow objects' 'malformed workflow identity JSON' "$sha" 310 1
reset
cat "$FIXTURES/jobs.clean" "$FIXTURES/jobs.clean" >"$FIXTURES/jobs"
refuse 'multiple jobs objects' 'malformed qualification jobs JSON' "$sha" 310 1
reset
cat "$FIXTURES/run.clean" "$FIXTURES/run.clean" >"$FIXTURES/run"
refuse 'multiple run objects' 'malformed qualification run JSON' "$sha" 310 1
reset
jq -c . "$FIXTURES/run.clean" | sed 's/^{"id"/{"conclusion":"failure","id"/' >"$FIXTURES/run"
refuse 'conflicting duplicate conclusion' 'malformed qualification run JSON' "$sha" 310 1
reset
jq -c . "$FIXTURES/run.clean" | sed 's/^{"id"/{"repository":{"disabled":true},"id"/' >"$FIXTURES/run"
refuse 'duplicate object key with different children' 'malformed qualification run JSON' "$sha" 310 1
reset
jq -c . "$FIXTURES/jobs.clean" | sed 's/"name":"consumer (macos-15)"/"status":"queued","name":"consumer (macos-15)"/' >"$FIXTURES/jobs"
refuse 'conflicting duplicate status in an array member' 'malformed qualification jobs JSON' "$sha" 310 1
reset
jq -c . "$FIXTURES/run.clean" | sed 's/"id":310/"id":310.0000000000000000001/' >"$FIXTURES/run"
refuse 'near-integer run ID' 'run attempt does not qualify' "$sha" 310 1
reset
{ printf '\000'; cat "$FIXTURES/run.clean"; } >"$FIXTURES/run"
refuse 'literal NUL before otherwise valid JSON' 'malformed qualification run JSON' "$sha" 310 1
reset
change jobs '.jobs[0].id=1e100'
refuse 'oversized job ID' 'required qualification jobs' "$sha" 310 1
reset
touch "$FIXTURES/api-failed"
refuse 'failed API command with otherwise valid stdout' 'cannot read qualification run attempt' "$sha" 310 1
