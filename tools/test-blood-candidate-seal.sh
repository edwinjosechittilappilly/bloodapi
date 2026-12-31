#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/candidate-seal.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sha=0123456789abcdef0123456789abcdef01234567
candidate=5e39bf1df33b6f948a10ad29dc8060682bf0233d
receipt() {
    jq -n --arg sha "$sha" --arg candidate "$candidate" --arg target "$1" --arg digest "$2" --arg result "$3" \
        '{source_sha:$sha,run_id:"20",run_attempt:"2",candidate_sha:$candidate,target:$target,digest:("sha256:"+$digest),result:$result}'
}
receipt linux-x86_64 48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6 qualified >"$work/linux"
receipt macos-arm64 d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028 qualified >"$work/macos"
seal() { /bin/sh "$here/seal-blood-candidate.sh" "$sha" "$1" 20 2 "$2" "$3"; }
refuse() {
    label=$1; shift
    if seal "$@" >"$work/output" 2>"$work/error" || [ -s "$work/output" ]; then
        printf 'FAIL %s produced a receipt\n' "$label" >&2
        exit 1
    fi
    printf 'PASS refuse %s\n' "$label"
}
seal success "$work/linux" "$work/macos" | jq -e --arg sha "$sha" \
  '.schema==2 and .complete==true and .run_id=="20" and .run_attempt=="2" and .source_sha==$sha and .baseline_pin=="0.0.25" and .candidate_version=="0.0.26" and .result=="qualified" and (.digests|length)==2' >/dev/null
printf 'PASS qualified receipt only for two exact successful hosts\n'
jq '.result="unqualified"' "$work/macos" >"$work/unqualified"
seal failure "$work/linux" "$work/unqualified" | jq -e '.complete==true and .result=="unqualified"' >/dev/null
printf 'PASS complete failed candidate recorded as unqualified\n'
refuse 'missing host' success "$work/linux" "$work/missing"
refuse 'duplicate host' success "$work/linux" "$work/linux"
refuse 'cancelled host matrix' cancelled "$work/linux" "$work/macos"
refuse 'green despite host failure' success "$work/linux" "$work/unqualified"
refuse 'qualified result on failed matrix' failure "$work/linux" "$work/macos"
jq '.source_sha="other"' "$work/macos" >"$work/wrong"
refuse 'different exact source' success "$work/linux" "$work/wrong"
jq '.digest="sha256:wrong"' "$work/macos" >"$work/wrong"
refuse 'wrong artifact digest' success "$work/linux" "$work/wrong"
jq '.run_id="21"' "$work/macos" >"$work/wrong"
refuse 'different run ID' success "$work/linux" "$work/wrong"
jq '.run_attempt="1"' "$work/macos" >"$work/wrong"
refuse 'previous attempt' success "$work/linux" "$work/wrong"
cat "$work/macos" "$work/macos" >"$work/wrong"
refuse 'multiple JSON objects for one host' success "$work/linux" "$work/wrong"
