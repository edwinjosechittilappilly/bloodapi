#!/bin/sh
# Seal the two verified host comparisons. No refs, releases, or pins are written.
set -eu
[ "$#" -eq 4 ] || { echo 'expected SOURCE_SHA MATRIX_RESULT LINUX_RECEIPT MACOS_RECEIPT' >&2; exit 2; }
case "$1" in ''|*[!0-9a-f]*) exit 2 ;; esac
[ "${#1}" -eq 40 ] || exit 2
jq -ne --arg sha "$1" --arg matrix "$2" --slurpfile linux "$3" --slurpfile macos "$4" '
    {"linux-x86_64":"sha256:48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6",
     "macos-arm64":"sha256:d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028"} as $digests |
    "5e39bf1df33b6f948a10ad29dc8060682bf0233d" as $candidate |
    def valid($receipt; $host): ($receipt | length) == 1 and ($receipt[0] |
        .source_sha == $sha and .target == $host and .candidate_sha == $candidate and
        .digest == $digests[$host] and (.result == "qualified" or .result == "unqualified"));
    if (valid($linux; "linux-x86_64") and valid($macos; "macos-arm64")) | not then
        error("missing or mismatched host receipt")
    else
        (if $linux[0].result == "qualified" and $macos[0].result == "qualified" then "qualified" else "unqualified" end) as $result |
        if ($matrix == "success" and $result == "qualified") or ($matrix == "failure" and $result == "unqualified") then
            {schema:1, complete:true, source_sha:$sha, baseline_pin:"0.0.25", candidate_version:"0.0.26",
             candidate_sha:$candidate, digests:$digests, result:$result}
        else error("matrix conclusion disagrees with its host receipts") end
    end
'
