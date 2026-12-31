#!/bin/sh
# Read-only qualification of release inputs; stdout is a single JSON object.
# Usage: preview-release-input.sh trunk FULL_SHA TAG ISSUE_COMMENT_ID
# The GitHub issue comment body is a JSON object containing tag, sha, evidence
# (requirement ID -> evidence string), migration, security, blood_pin
# ({version, source_sha}), and excluded_profiles (a nonempty string array).
set -eu
export LC_ALL=C
export TZ=UTC
fail() { printf '%s\n' "preview input: $*" >&2; exit 1; }
[ "$#" -eq 4 ] || fail 'expected trunk FULL_SHA TAG ISSUE_COMMENT_ID'
ref=$1 sha=$2 tag=$3 comment_id=$4
[ "$ref" = trunk ] || fail 'ref must be literal trunk'
[ "${#sha}" -eq 40 ] && case "$sha" in *[!0-9a-f]*) false;; *) true;; esac || fail 'candidate must be a full lowercase SHA'
case "$tag" in v0.1.0-alpha.*) number=${tag#v0.1.0-alpha.};; *) fail 'invalid preview tag';; esac
case "$number" in ''|0*|*[!0-9]*) fail 'invalid preview tag';; esac
case "$comment_id" in ''|0*|*[!0-9]*) fail 'invalid issue comment ID';; esac
repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || fail 'cannot identify repository'
printf '%s\n' "$repo" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || fail 'invalid repository name'
origin=$(git remote get-url origin) || fail 'cannot identify origin'
case "$origin" in
    "https://github.com/$repo"|"https://github.com/$repo.git"|"git@github.com:$repo"|"git@github.com:$repo.git"|"ssh://git@github.com/$repo"|"ssh://git@github.com/$repo.git") ;;
    *) fail 'origin and GitHub repository differ' ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/preview-input.XXXXXXXX") || fail 'cannot create temporary directory'
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
# FETCH_HEAD is not a branch or tag and no local release ref is written.
git fetch --no-tags --refmap= origin refs/heads/trunk >/dev/null || fail 'cannot fetch trunk'
trunk=$(git rev-parse FETCH_HEAD) || fail 'cannot resolve fetched trunk'
git show "$sha:CHANGELOG.md" > "$tmp/changelog" || fail 'candidate has no changelog'
git show "$sha:package.lock" > "$tmp/lock" || fail 'candidate has no package lock'
git show "$sha:tools/blood-candidate.sh" > "$tmp/candidate" || fail 'candidate has no toolchain pin'
toolchain=$(sed -n 's/^version=\([0-9][0-9.]*\)$/\1/p' "$tmp/candidate")
[ "$(printf '%s\n' "$toolchain" | wc -l | tr -d ' ')" -eq 1 ] && printf '%s\n' "$toolchain" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail 'cannot identify active toolchain version'
# The http dependency is the active upstream source pin.
awk '
  /LockedDep \{/ { names=urls=refs=commits=0; http=0 }
  /^[[:space:]]*name:/ { names++; if ($0 ~ /^[[:space:]]*name: "http"[[:space:]]*$/) http=1 }
  /^[[:space:]]*url:/ { urls++ }
  /^[[:space:]]*ref:/ { refs++ }
  /^[[:space:]]*commit:/ { commits++ }
  /^    }/ { if (http) { found++; if (names != 1 || urls != 1 || refs != 1 || commits != 1) bad=1 } }
  END { if (found != 1 || bad) exit 1 }
' "$tmp/lock" || fail 'ambiguous upstream source pin'
pin=$(awk '/LockedDep \{/ { name=""; commit="" } /name: "http"/ { name="http" } /commit: "/ { x=$0; sub(/^.*commit: "/,"",x); sub(/".*$/,"",x); commit=x } /^    }/ { if (name=="http") print commit }' "$tmp/lock")
pin_ref=$(awk '/LockedDep \{/ { name=""; ref="" } /name: "http"/ { name="http" } /ref: "/ { x=$0; sub(/^.*ref: "/,"",x); sub(/".*$/,"",x); ref=x } /^    }/ { if (name=="http") print ref }' "$tmp/lock")
pin_url=$(awk '/LockedDep \{/ { name=""; url="" } /name: "http"/ { name="http" } /url: "/ { x=$0; sub(/^.*url: "/,"",x); sub(/".*$/,"",x); url=x } /^    }/ { if (name=="http") print url }' "$tmp/lock")
[ "${#pin}" -eq 40 ] && case "$pin" in *[!0-9a-f]*) false;; *) true;; esac || fail 'cannot identify active upstream source pin'
[ "$pin_ref" = "refs/tags/v$toolchain" ] || fail 'source and toolchain pins disagree'
[ "$pin_url" = 'https://github.com/anomalyco/blood.git' ] || fail 'invalid upstream source origin'
# Resolve the official tag, following annotated tag objects with a finite bound.
gh api "repos/anomalyco/blood/git/ref/tags/v$toolchain" > "$tmp/upstream" || fail 'cannot read upstream tag'
depth=0
while :; do
    object=$(jq -ser 'if length != 1 then error("expected one object") else .[0].object end |
      if (.type == "tag" or .type == "commit") and (.sha | type == "string" and length == 40 and test("^[0-9a-f]+$")) then [.type,.sha] | join(" ") else error("invalid tag object") end' "$tmp/upstream") || fail 'invalid upstream tag object'
    type=${object%% *}
    upstream_sha=${object#* }
    [ "$type" = tag ] || break
    depth=$((depth + 1))
    [ "$depth" -le 8 ] || fail 'upstream tag nesting exceeds limit'
    gh api "repos/anomalyco/blood/git/tags/$upstream_sha" > "$tmp/upstream" || fail 'cannot read upstream annotated tag'
done
[ "$upstream_sha" = "$pin" ] || fail 'upstream tag and source pin disagree'
version=${tag#v}
# Parse the actual committed changelog. Version sections must be descending and
# the selected section must be dated, substantive, and link this repo's PRs.
jq -Rs --arg v "$version" --arg repo "$repo" '
  def number: capture("^0\\.1\\.0-alpha\\.(?<n>[1-9][0-9]*)$").n;
  def greater($a;$b): ($a|length) > ($b|length) or (($a|length) == ($b|length) and $a > $b);
  (split("\n")) as $original |
  (gsub("(?<comment><!--(?s:.*?)(-->|$))"; .comment | gsub("[^\n]"; "")) | split("\n")) as $lines |
  [range(0; $lines|length) as $i | select($lines[$i] | startswith("## ")) | {i:$i, line:$lines[$i]}] as $heads |
  [$heads[] | select(.line | test("^## \\[0\\.1\\.0-alpha\\."))] as $versions |
  if ([$heads[] | select(.line == "## [Unreleased]")] | length) != 1 then error("missing or duplicate Unreleased") else . end |
  if any($versions[]; (.line | test("^## \\[0\\.1\\.0-alpha\\.[1-9][0-9]*\\] - [0-9]{4}-[0-9]{2}-[0-9]{2}$") | not)) then error("malformed preview section") else . end |
  [$versions[] | . + (.line | capture("^## \\[(?<version>[^]]+)\\] - (?<date>.*)$")) | .n = (.version | number)] as $sections |
  ([$heads[] | select(.line == "## [Unreleased]")][0].i) as $unreleased |
  if any($sections[]; .i < $unreleased) then error("Unreleased must precede all preview sections") else . end |
  if any(range(0; ($sections|length)-1); . as $i | greater($sections[$i].n; $sections[$i+1].n) | not) then error("preview sections not strictly newest first") else . end |
  if ([$sections[] | select(.version == $v)] | length) != 1 then error("missing or duplicate selected section") else . end |
  ($sections[] | select(.version == $v)) as $s |
  if (try ($s.date | strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d")) catch "") != $s.date then error("invalid section date") else . end |
  ([$heads[] | select(.i > $s.i) | .i][0] // ($lines|length)) as $end |
  ($original[$s.i:$end] | join("\n") | rtrimstr("\n")) as $section |
  ($lines[$s.i:$end] | join("\n")) as $visible |
  ([$lines[$s.i+1:$end][] | select(test("^[[:space:]]*[-*] "))]) as $entries |
  if ($entries|length) == 0 or any($entries[]; test("(?i)(todo|tbd|placeholder|coming soon|to be (determined|added))") or (gsub("\\[[^]]*\\]\\([^)]*\\)"; "") | test("[[:alpha:]]{3}") | not)) then error("empty or unfinished notes") else . end |
  ([$visible | scan("https://github[.]com/[^/ )]+/[^/ )]+/pull/[1-9][0-9]*(?=[)#?[:space:]]|$)") | select(startswith("https://github.com/" + $repo + "/pull/")) | split("/") | last] | unique) as $prs |
  if ($prs|length) == 0 then error("section has no repository PR link") else {section:$section, prs:$prs} end
' < "$tmp/changelog" > "$tmp/section" || fail 'invalid changelog'
# Always query comment by ID, never accept an author or record supplied by caller.
gh api "repos/$repo/issues/comments/$comment_id" > "$tmp/comment" || fail 'cannot read issue comment'
jq -se --arg repo "$repo" --arg tag "$tag" --arg sha "$sha" --arg pin "$pin" --arg toolchain "$toolchain" --arg id "$comment_id" '
  def meaningful: type == "string" and (gsub("^[[:space:]]+|[[:space:]]+$"; "") | test("[[:alnum:]]") and (test("(?i)^(todo|tbd|none|n/?a|placeholder)$") | not));
  if length != 1 then error("expected one comment") else .[0] end |
  (.issue_url | capture("/issues/(?<n>[1-9][0-9]*)$").n) as $issue |
  (.issue_url == ("https://api.github.com/repos/" + $repo + "/issues/" + $issue)) and
  (.html_url == ("https://github.com/" + $repo + "/issues/" + $issue + "#issuecomment-" + $id) or
   .html_url == ("https://github.com/" + $repo + "/pull/" + $issue + "#issuecomment-" + $id)) and
  (.author_association == "OWNER") and (.user.login | meaningful) and
  (try (.body | fromjson) catch null | if type != "object" then false else
    .tag == $tag and .sha == $sha and .blood_pin == {version:$toolchain, source_sha:$pin} and
    (.migration | meaningful) and (.security | meaningful) and
    (.excluded_profiles | type == "array" and length > 0 and all(.[]; meaningful)) and
    (.evidence | type == "object" and (.C01 | meaningful) and (.C02 | meaningful) and all(to_entries[]; (.key | test("^(C0[1-8]|B0[1-6])$")) and (.value | meaningful))) and
    (. as $record | all(["C03","C04","C05","C06","C07","C08","B01","B02","B03","B04","B05","B06"][]; . as $id | ($record.evidence | has($id)) or any($record.excluded_profiles[]; test("(^|[^A-Za-z0-9])" + $id + "([^A-Za-z0-9]|$)"))))
  end)
' "$tmp/comment" >/dev/null || fail 'invalid or untrusted maintainer record'
comment_url=$(jq -r .html_url "$tmp/comment")
for pr in $(jq -r '.prs[]' "$tmp/section"); do
    gh api "repos/$repo/pulls/$pr" > "$tmp/pr" || fail "cannot read PR $pr"
    jq -se --argjson n "$pr" 'length == 1 and (.[0] | .number == $n and .base.ref == "trunk" and (.merged_at | type == "string" and length > 0) and (.merge_commit_sha | type == "string" and test("^[0-9a-f]{40}$")))' "$tmp/pr" >/dev/null || fail "PR $pr is not merged into trunk"
    merge=$(jq -r .merge_commit_sha "$tmp/pr")
    git merge-base --is-ancestor "$merge" "$sha" || fail "PR $pr is not in candidate history"
done
# Enumerate all remote tags, including annotated tag peeled targets. Never fetch
# or create a tag. Releases are separately enumerated to find the next version.
git ls-remote --tags origin > "$tmp/refs" || fail 'cannot read remote tags'
gh api --paginate --slurp "repos/$repo/releases?per_page=100" > "$tmp/releases" || fail 'cannot list releases'
jq -se 'length == 1 and (.[0] | type == "array" and all(.[]; type == "array") and all(.[][] | select(.tag_name | startswith("v0.1.0-alpha.")); .prerelease == true and .draft == false))' "$tmp/releases" >/dev/null || fail 'unexpected or unpublished preview release metadata'
awk '{print $2}' "$tmp/refs" | sed 's@^refs/tags/@@; s/\^{}$//' | sort -u > "$tmp/tags"
if grep '^v0\.1\.0-alpha' "$tmp/tags" | grep -Ev '^v0\.1\.0-alpha\.[1-9][0-9]*$' >/dev/null; then fail 'malformed existing preview tag'; fi
jq -r '.[][] | .tag_name' "$tmp/releases" > "$tmp/release-tags"
if grep '^v0\.1\.0-alpha' "$tmp/release-tags" | grep -Ev '^v0\.1\.0-alpha\.[1-9][0-9]*$' >/dev/null; then fail 'malformed existing preview release'; fi
# Decimal strings are sorted by length and lexicographically, avoiding integer overflow.
next=$(sed -n 's/^v0\.1\.0-alpha\.\([1-9][0-9]*\)$/\1/p' "$tmp/release-tags" | awk '{print length($0),$0}' | sort -n -k1,1 -k2,2 | tail -1 | awk '{s=$2; if(s=="") s="0"; carry=1; out=""; for(i=length(s);i>0;i--){d=substr(s,i,1)+carry; carry=(d==10); if(carry)d=0; out=d out} if(carry)out="1" out; print out}')
[ -n "$next" ] || next=1
# A remote tag must resolve to the requested commit (peel annotated tags).
raw=$(awk -v r="refs/tags/$tag" '$2==r {print $1}' "$tmp/refs")
peeled=$(awk -v r="refs/tags/$tag^{}" '$2==r {print $1}' "$tmp/refs")
if [ -n "$raw" ]; then [ "${peeled:-$raw}" = "$sha" ] || fail 'tag points to another commit'; fi
jq --arg tag "$tag" '[.[][] | select(.tag_name == $tag)]' "$tmp/releases" > "$tmp/matching"
count=$(jq length "$tmp/matching")
[ "$count" -le 1 ] || fail 'duplicate release metadata'
if [ "$count" -eq 1 ]; then
    [ -n "$raw" ] || fail 'release tag is missing'
    jq -e --arg tag "$tag" --arg url "$comment_url" --slurpfile section "$tmp/section" '.[0] | .tag_name == $tag and .name == $tag and .prerelease == true and .draft == false and .body == ($section[0].section + "\n\nEvidence: " + $url)' "$tmp/matching" >/dev/null || fail 'existing release metadata conflicts'
    git merge-base --is-ancestor "$sha" "$trunk" || fail 'published candidate is not in trunk history'
    status=published
else
    [ "$trunk" = "$sha" ] || fail 'unpublished candidate is not current trunk'
    [ "$tag" = "v0.1.0-alpha.$next" ] || fail 'tag is not next published preview version'
    # An orphaned or future tag is not silently skipped.
    while IFS= read -r other; do
        case "$other" in v0.1.0-alpha.*) [ "$other" = "$tag" ] || grep -Fx "$other" "$tmp/release-tags" >/dev/null || fail 'another unpublished preview tag exists' ;; esac
    done < "$tmp/tags"
    if [ -n "$raw" ]; then status=resume; else status=new; fi
fi
jq -n --arg status "$status" --arg ref "$ref" --arg sha "$sha" --arg tag "$tag" --arg comment_url "$comment_url" --arg pin "$pin" --arg toolchain "$toolchain" --slurpfile section "$tmp/section" '{status:$status,ref:$ref,sha:$sha,tag:$tag,comment_url:$comment_url,blood_pin:{version:$toolchain,source_sha:$pin},changelog_section:$section[0].section,release_body:($section[0].section + "\n\nEvidence: " + $comment_url)}'
