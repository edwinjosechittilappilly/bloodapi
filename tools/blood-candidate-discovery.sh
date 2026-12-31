#!/bin/sh
# Discovery only: release metadata and checksums are not qualification evidence.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
pin=$(sh "$root/tools/blood-candidate.sh" tag)
source_sha=$(git -C "$root" rev-parse --verify 'HEAD^{commit}')
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
DISCOVERY_PID=$$
export DISCOVERY_PID

# Bound network operations even outside GitHub Actions' job deadline.
gh() {
    /usr/bin/perl -MPOSIX=setsid -e '
        my $pid = fork();
        defined $pid or die "fork: $!";
        if (!$pid) {
            setsid() >= 0 or die "setsid: $!";
            exec @ARGV or die "exec: $!";
        }
        my $signal = 0;
        $SIG{ALRM} = sub { $signal = 14 };
        $SIG{HUP} = sub { $signal = 1 };
        $SIG{INT} = sub { $signal = 2 };
        $SIG{TERM} = sub { $signal = 15 };
        alarm 60;
        while (1) {
            my $done = waitpid($pid, 0);
            if ($done == $pid) {
                my $status = $?;
                alarm 0;
                exit($signal ? 128 + $signal : ($status & 127 ? 128 + ($status & 127) : $status >> 8));
            }
            if ($signal) {
                kill "TERM", -$pid;
                kill "TERM", $pid;
                select undef, undef, undef, 0.1;
                kill "KILL", -$pid;
                kill "KILL", $pid;
                waitpid($pid, 0);
                exit 128 + $signal;
            }
            $!{EINTR} or die "waitpid: $!";
        }
    ' "$(command -v gh)" "$@"
}

report() {
    jq -n --arg status "$1" --arg reason "$2" --arg pin "$pin" \
        --arg source "$source_sha" --argjson candidate "${candidate:-null}" \
        '{status:$status, reason:$reason, active_blood_pin:$pin, bloodapi_source_sha:$source,
          changelog:("https://blood-lang.org/changelog" + (if ($candidate.tag | type) == "string" then "#" + ($candidate.tag | if startswith("v") then . else "v" + . end) else "" end)),
          candidate:$candidate}'
}

if ! gh api --paginate --slurp 'repos/anomalyco/blood/releases?per_page=100' > "$tmp/releases.json"; then
    report source-unavailable 'Unable to retrieve published Blood releases.'
    exit 0
fi

# Compare numeric identifiers as decimal strings, not floating point numbers.
# Build metadata does not affect SemVer precedence.
if ! candidate=$(jq -cr --arg pin "$pin" '
    def parse:
      capture("^v?(?<major>0|[1-9][0-9]*)\\.(?<minor>0|[1-9][0-9]*)\\.(?<patch>0|[1-9][0-9]*)(?:-(?<pre>[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*))?(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?$") |
      .pre = (if .pre == null then null else (.pre | split(".")) end) |
      select(.pre == null or all(.pre[]; (test("^[0-9]+$") | not) or test("^(0|[1-9][0-9]*)$")));
    def numcmp($a; $b): if ($a|length) != ($b|length) then (if ($a|length) > ($b|length) then 1 else -1 end) elif $a == $b then 0 elif $a > $b then 1 else -1 end;
    def precmp($a; $b):
      if $a == null and $b == null then 0 elif $a == null then 1 elif $b == null then -1
      else reduce range(0; ([$a|length, $b|length] | max)) as $i (0;
        if . != 0 then . elif $i >= ($a|length) then -1 elif $i >= ($b|length) then 1
        elif $a[$i] == $b[$i] then 0
        elif ($a[$i]|test("^[0-9]+$")) and ($b[$i]|test("^[0-9]+$")) then numcmp($a[$i];$b[$i])
        elif ($a[$i]|test("^[0-9]+$")) then -1 elif ($b[$i]|test("^[0-9]+$")) then 1
        elif $a[$i] > $b[$i] then 1 else -1 end) end;
    def compare($a; $b):
      reduce ["major","minor","patch"][] as $k (0; if . == 0 then numcmp($a[$k]; $b[$k]) else . end) |
      if . == 0 then precmp($a.pre; $b.pre) else . end;
    ($pin | [parse] | if length == 1 then .[0] else error("invalid active Blood pin") end) as $active |
    if type != "array" or any(.[]; type != "array") then error("invalid release response") else . end |
    [ .[][] | select(.draft == false and .published_at != null) | . as $release |
      (.tag_name | parse) as $version | {release:$release, version:$version} ] |
    reduce .[] as $item (null;
      if compare($item.version; $active) <= 0 then .
      elif . == null or compare($item.version; .version) > 0 then $item else . end) |
    if . == null then null else .release | {tag:.tag_name, release_url:.html_url, published_at, assets} end
' "$tmp/releases.json"); then
    report source-unavailable 'Release response or active pin could not be interpreted.'
    exit 0
fi
if [ "$candidate" = null ]; then
    report no-new 'No published SemVer release is newer than the active pin.'
    exit 0
fi

tag=$(printf '%s' "$candidate" | jq -r .tag)
version=${tag#v}
if ! object=$(gh api "repos/anomalyco/blood/git/ref/tags/$tag" --jq '.object | {type,sha}'); then
    report source-unavailable 'Unable to resolve the published release tag.'
    exit 0
fi
# Git tags can point to other annotated tags; only a full commit SHA is usable.
depth=0
while :; do
    type=$(printf '%s' "$object" | jq -r '.type // empty')
    sha=$(printf '%s' "$object" | jq -r '.sha // empty')
    if ! printf '%s\n' "$sha" | grep -Eq '^[0-9a-f]{40}$'; then
        report source-unavailable 'Release tag did not resolve to a full Git SHA.'
        exit 0
    fi
    case "$type" in
        commit) break ;;
        tag)
            depth=$((depth + 1))
            if [ "$depth" -gt 10 ] || ! object=$(gh api "repos/anomalyco/blood/git/tags/$sha" --jq '.object | {type,sha}'); then
                report source-unavailable 'Unable to peel the annotated release tag to a commit.'
                exit 0
            fi ;;
        *) report source-unavailable 'Release tag does not point to a commit.'; exit 0 ;;
    esac
done
candidate=$(printf '%s' "$candidate" | jq -c --arg sha "$sha" '. + {source_sha:$sha}')

# Check unique uploaded assets and the SHA256SUMS asset against GitHub metadata.
for name in "blood-$version-macos-arm64.tar.gz" "blood-$version-linux-x86_64.tar.gz" SHA256SUMS.txt; do
    if ! printf '%s' "$candidate" | jq -e --arg name "$name" '
      [.assets[] | select(.name == $name)] | length == 1 and (.[0] | .state == "uploaded" and (.size | type == "number" and . > 0) and (.digest | type == "string" and test("^sha256:[0-9a-f]{64}$")))
    ' >/dev/null; then
        report new-unverified "Missing, duplicate, or invalid release asset metadata: $name."
        exit 0
    fi
done
if ! gh release download "$tag" --repo anomalyco/blood --pattern SHA256SUMS.txt --dir "$tmp"; then
    report new-unverified 'Unable to retrieve the release checksum manifest.'
    exit 0
fi
manifest_expected=$(printf '%s' "$candidate" | jq -r '.assets[] | select(.name == "SHA256SUMS.txt") | .digest')
manifest_actual=sha256:$(shasum -a 256 "$tmp/SHA256SUMS.txt" | awk '{print $1}')
if [ "$manifest_actual" != "$manifest_expected" ]; then
    report new-unverified 'Checksum manifest does not match its GitHub asset digest.'
    exit 0
fi
for target in macos-arm64 linux-x86_64; do
    name=blood-$version-$target.tar.gz
    expected=$(printf '%s' "$candidate" | jq -r --arg name "$name" '.assets[] | select(.name == $name) | .digest')
    actual=$(awk -v name="$name" '$2 == name || $2 == "*" name {print "sha256:" $1}' "$tmp/SHA256SUMS.txt")
    if [ "$actual" != "$expected" ]; then
        report new-unverified "Checksum manifest disagrees with release metadata for $name."
        exit 0
    fi
done
candidate=$(printf '%s' "$candidate" | jq -c --arg version "$version" '
  .assets |= map(select(.name == ("blood-" + $version + "-macos-arm64.tar.gz") or .name == ("blood-" + $version + "-linux-x86_64.tar.gz")) | {name, digest, size, browser_download_url})')

# Qualification producer contract: the repository-owned
# blood-candidate-qualification.yml uploads attempt-named artifacts only
# after qualification completes. Its qualification.json is schema 2 with
# complete:true, run_id, run_attempt, source_sha, baseline_pin, candidate_version, candidate_sha,
# digests keyed by linux-x86_64 and macos-arm64, and result qualified or
# unqualified. Only a completed success/failure run from this repository, on
# the default branch at this exact BloodAPI commit, triggered by schedule or
# workflow_dispatch can supply evidence; the entire tuple must match.
if ! repo_data=$(gh repo view "${GITHUB_REPOSITORY:-}" --json nameWithOwner,defaultBranchRef); then
    report source-unavailable 'Unable to identify the BloodAPI repository and default branch.'
    exit 0
fi
repo=$(printf '%s' "$repo_data" | jq -r .nameWithOwner)
branch=$(printf '%s' "$repo_data" | jq -r .defaultBranchRef.name)
if ! gh api --paginate --slurp "repos/$repo/actions/workflows?per_page=100" > "$tmp/workflows.json" ||
   ! jq -e 'type == "array" and all(.[]; .workflows | type == "array")' "$tmp/workflows.json" >/dev/null; then
    report source-unavailable 'Unable to enumerate qualification workflows.'
    exit 0
fi
workflow=$(jq -r '[.[].workflows[] | select(.path == ".github/workflows/blood-candidate-qualification.yml")] | if length == 1 then .[0].id elif length == 0 then empty else error("duplicate workflow") end' "$tmp/workflows.json") || {
    report source-unavailable 'Qualification workflow identity is ambiguous.'
    exit 0
}
if [ -n "$workflow" ]; then
    if ! gh api --paginate --slurp "repos/$repo/actions/workflows/$workflow/runs?per_page=100&status=completed&head_sha=$source_sha" > "$tmp/runs.json" ||
       ! jq -e 'type == "array" and all(.[]; .workflow_runs | type == "array")' "$tmp/runs.json" >/dev/null; then
        report source-unavailable 'Unable to enumerate qualification runs.'
        exit 0
    fi
    jq -r --arg branch "$branch" --arg sha "$source_sha" --arg repo "$repo" --argjson workflow "$workflow" \
        '[.[].workflow_runs[] | select(.workflow_id == $workflow and .head_branch == $branch and .head_sha == $sha and .head_repository.full_name == $repo and (.event == "schedule" or .event == "workflow_dispatch") and .status == "completed" and (.conclusion == "success" or .conclusion == "failure") and (.id | type == "number" and . > 0 and floor == .) and (.run_attempt | type == "number" and . > 0 and floor == .))] | sort_by(.id) | reverse | .[] | [.id, .run_attempt, .conclusion, .html_url] | @tsv' \
        "$tmp/runs.json" > "$tmp/runs"
    while IFS="$(printf '\t')" read -r run_id run_attempt conclusion run_url; do
        if ! gh api --paginate --slurp "repos/$repo/actions/runs/$run_id/artifacts?per_page=100" > "$tmp/artifacts.json" ||
           ! jq -e 'type == "array" and all(.[]; .artifacts | type == "array")' "$tmp/artifacts.json" >/dev/null; then
            report source-unavailable 'Unable to enumerate qualification artifacts.'
            exit 0
        fi
        artifact=$(jq -r --arg name "blood-candidate-qualification-attempt-$run_attempt" '[.[].artifacts[] | select(.name == $name and .expired == false)] | if length == 1 then .[0].id elif length == 0 then empty else error("duplicate artifact") end' "$tmp/artifacts.json") || {
            report source-unavailable 'Qualification artifact identity is ambiguous.'
            exit 0
        }
        [ -n "$artifact" ] || continue
        if ! gh api "repos/$repo/actions/artifacts/$artifact/zip" > "$tmp/evidence.zip" ||
           [ "$(unzip -Z1 "$tmp/evidence.zip")" != qualification.json ] ||
           ! unzip -p "$tmp/evidence.zip" qualification.json > "$tmp/qualification.json"; then
            report source-unavailable 'Unable to retrieve an unambiguous qualification artifact.'
            exit 0
        fi
        if ! jq -sc 'if length == 1 and (.[0] | type == "object") then .[0] else error("expected one qualification object") end' "$tmp/qualification.json" > "$tmp/qualification-normalized.json"; then
            report source-unavailable 'Qualification artifact is not exactly one JSON object.'
            exit 0
        fi
        mv "$tmp/qualification-normalized.json" "$tmp/qualification.json"
        if ! jq -e '
          type == "object" and .schema == 2 and .complete == true and
          (keys | sort == (["schema","complete","run_id","run_attempt","source_sha","baseline_pin","candidate_version","candidate_sha","digests","result"] | sort)) and
          (.run_id | type == "string" and test("^[1-9][0-9]*$")) and
          (.run_attempt | type == "string" and test("^[1-9][0-9]*$")) and
          (.source_sha | type == "string" and test("^[0-9a-f]{40}$")) and
          (.baseline_pin | type == "string") and (.candidate_version | type == "string") and
          (.candidate_sha | type == "string" and test("^[0-9a-f]{40}$")) and
          (.digests | type == "object" and (keys | sort == ["linux-x86_64","macos-arm64"]) and
            (."linux-x86_64" | type == "string" and test("^sha256:[0-9a-f]{64}$")) and
            (."macos-arm64" | type == "string" and test("^sha256:[0-9a-f]{64}$"))) and
          (.result == "qualified" or .result == "unqualified")
        ' "$tmp/qualification.json" >/dev/null; then
            report source-unavailable 'Qualification artifact has invalid or incomplete evidence.'
            exit 0
        fi
        linux=$(printf '%s' "$candidate" | jq -r '.assets[] | select(.name | endswith("-linux-x86_64.tar.gz")) | .digest')
        macos=$(printf '%s' "$candidate" | jq -r '.assets[] | select(.name | endswith("-macos-arm64.tar.gz")) | .digest')
        if jq -e --arg source "$source_sha" --arg pin "${pin#v}" --arg version "$version" \
            --arg sha "$sha" --arg linux "$linux" --arg macos "$macos" \
            --arg run_id "$run_id" --arg run_attempt "$run_attempt" --arg conclusion "$conclusion" \
            '.source_sha == $source and .baseline_pin == $pin and .candidate_version == $version and .candidate_sha == $sha and .digests."linux-x86_64" == $linux and .digests."macos-arm64" == $macos and .run_id == $run_id and .run_attempt == $run_attempt and (($conclusion == "success" and .result == "qualified") or ($conclusion == "failure" and .result == "unqualified"))' \
            "$tmp/qualification.json" >/dev/null; then
            if ! gh api "repos/$repo/actions/runs/$run_id" > "$tmp/current-run.json"; then
                report source-unavailable 'Unable to recheck qualification run.'
                exit 0
            fi
            if ! jq -e --arg id "$run_id" --arg attempt "$run_attempt" --arg conclusion "$conclusion" \
                '(.id | tostring) == $id and (.run_attempt | tostring) == $attempt and .status == "completed" and .conclusion == $conclusion' "$tmp/current-run.json" >/dev/null; then
                continue
            fi
            evidence=$(jq -c --arg run_url "$run_url" '. + {run_url:$run_url}' "$tmp/qualification.json")
            candidate=$(printf '%s' "$candidate" | jq -c --argjson evidence "$evidence" '. + {evidence:$evidence}')
            report evaluated 'A completed qualification run recorded evidence for this exact candidate and baseline.'
            exit 0
        fi
    done < "$tmp/runs"
fi
report new-unverified 'Published candidate metadata and checksum manifest agree; no matching completed qualification evidence was found.'
