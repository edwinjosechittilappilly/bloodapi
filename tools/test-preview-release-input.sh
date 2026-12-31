#!/bin/sh
# Focused, offline acceptance: sh tools/test-preview-release-input.sh
set -eu
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/preview-test.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/bin" "$tmp/data"
export FIXTURES="$tmp/data" PATH="$tmp/bin:$PATH"
sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
pin=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
cat > "$tmp/bin/git" <<'GIT'
#!/bin/sh
case "$1" in
 remote) printf 'https://github.com/owner/repo.git\n';;
 fetch) exit 0;;
 rev-parse) cat "$FIXTURES/trunk";;
 show) case "$2" in *:CHANGELOG.md) cat "$FIXTURES/changelog";; *:package.lock) cat "$FIXTURES/lock";; *:tools/blood-candidate.sh) printf 'version=0.0.25\n';; *) exit 1;; esac;;
 merge-base) [ "$(cat "$FIXTURES/ancestor")" = yes ];;
 ls-remote) cat "$FIXTURES/refs";;
 *) exit 1;;
esac
GIT
cat > "$tmp/bin/gh" <<'GH'
#!/bin/sh
case "$1 $2" in
 'repo view') echo 'owner/repo';;
 'api repos/owner/repo/issues/comments/123') cat "$FIXTURES/comment";;
 'api repos/owner/repo/pulls/7') cat "$FIXTURES/pr";;
 'api --paginate') cat "$FIXTURES/releases";;
 *) printf 'unexpected gh call: %s\n' "$*" >&2; exit 1;;
esac
GH
chmod +x "$tmp/bin/git" "$tmp/bin/gh"
printf '%s\n' "$sha" > "$FIXTURES/trunk"
printf 'yes\n' > "$FIXTURES/ancestor"
printf 'Lock {\n    LockedDep {\n      name: "http"\n      ref: "refs/tags/v0.0.25"\n      commit: "%s"\n    }\n}\n' "$pin" > "$FIXTURES/lock"
cat > "$FIXTURES/changelog" <<'NOTES'
# Changelog
## [Unreleased]
## [0.1.0-alpha.1] - 2026-12-29
### Added
- Typed HTTP support ([#7](https://github.com/owner/repo/pull/7)).
NOTES
jq -n --arg sha "$sha" --arg pin "$pin" '{tag:"v0.1.0-alpha.1",sha:$sha,blood_pin:{version:"0.0.25",source_sha:$pin},migration:"No migration required",security:"Reviewed preview scope",evidence:{C01:"fixture run",C02:"wire run"},excluded_profiles:["C03 C04 C05 C06 C07 C08 B01 B02 B03 B04 B05 B06"]} | {body:tojson,issue_url:"https://api.github.com/repos/owner/repo/issues/9",html_url:"https://github.com/owner/repo/issues/9#issuecomment-123",author_association:"OWNER",user:{login:"maintainer"}}' > "$FIXTURES/comment"
jq -n --arg sha "$sha" '{number:7,base:{ref:"trunk"},merged_at:"2026-12-29T12:00:00Z",merge_commit_sha:$sha}' > "$FIXTURES/pr"
printf '[]\n' > "$FIXTURES/refs"
printf '[[]]\n' > "$FIXTURES/releases"
run() { sh "$here/preview-release-input.sh" "$@" > "$tmp/out" 2> "$tmp/err"; }
valid() { run trunk "$sha" v0.1.0-alpha.1 123 || { cat "$tmp/err" >&2; exit 1; }; jq -e --arg s "$1" '.status == $s' "$tmp/out" >/dev/null; }
invalid() { if run "$@"; then printf 'unexpected success: %s\n' "$*" >&2; exit 1; fi; }
mutate() { jq "$1" "$FIXTURES/$2" > "$tmp/mutated"; mv "$tmp/mutated" "$FIXTURES/$2"; }
valid new
printf '[[]]\n' >> "$FIXTURES/releases"
invalid trunk "$sha" v0.1.0-alpha.1 123
printf '[[]]\n' > "$FIXTURES/releases"
invalid feature "$sha" v0.1.0-alpha.1 123
invalid trunk "$sha" v0.1.0-alpha.01 123
invalid trunk "$sha" v0.1.0-alpha.2 123
invalid trunk bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb v0.1.0-alpha.1 123
invalid trunk "$sha
bad" v0.1.0-alpha.1 123
invalid trunk "$sha" "v0.1.0-alpha.1
bad" 123
invalid trunk "$sha" v0.1.0-alpha.1 "123
bad"
cp "$FIXTURES/comment" "$tmp/original"
cat "$tmp/original" >> "$FIXTURES/comment"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.author_association="CONTRIBUTOR"' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.body |= (fromjson | .evidence.C01="" | tojson)' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.body |= (fromjson | .blood_pin.source_sha="cccccccccccccccccccccccccccccccccccccccc" | tojson)' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.body |= (fromjson | .sha="cccccccccccccccccccccccccccccccccccccccc" | tojson)' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.body |= (fromjson | .excluded_profiles=["C030 C04 C05 C06 C07 C08 B01 B02 B03 B04 B05 B06"] | tojson)' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.issue_url="https://api.github.com/repos/evil/repo/issues/9"' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
cp "$FIXTURES/changelog" "$tmp/notes"
printf '\n## [0.1.0-alpha.1] - 2026-12-29\n- Duplicate\n' >> "$FIXTURES/changelog"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/notes" "$FIXTURES/changelog"
sed 's/Typed HTTP support/TODO/' "$tmp/notes" > "$FIXTURES/changelog"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/notes" "$FIXTURES/changelog"
sed 's/2026-12-29/2026-02-31/' "$tmp/notes" > "$FIXTURES/changelog"
invalid trunk "$sha" v0.1.0-alpha.1 123
sed 's@owner/repo/pull/7@owner/repo/pull/7evil@' "$tmp/notes" > "$FIXTURES/changelog"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/notes" "$FIXTURES/changelog"
printf 'no\n' > "$FIXTURES/ancestor"
invalid trunk "$sha" v0.1.0-alpha.1 123
printf 'yes\n' > "$FIXTURES/ancestor"
cp "$FIXTURES/pr" "$tmp/pr"
cat "$tmp/pr" >> "$FIXTURES/pr"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/pr" "$FIXTURES/pr"
mutate '.merge_commit_sha="not-a-sha"' pr
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/pr" "$FIXTURES/pr"
mutate '.merged_at=null' pr
invalid trunk "$sha" v0.1.0-alpha.1 123
mutate '.merged_at="2026-12-29T12:00:00Z"' pr
printf '%s\trefs/tags/v0.1.0-alpha.1\n' "$sha" > "$FIXTURES/refs"
valid resume
printf '%s\trefs/tags/v0.1.0-alpha.1\n' "$pin" > "$FIXTURES/refs"
invalid trunk "$sha" v0.1.0-alpha.1 123
printf '%s\trefs/tags/v0.1.0-alpha.1\n' "$sha" > "$FIXTURES/refs"
section=$(sed -n '/^## \[0.1.0-alpha.1\]/,$p' "$tmp/notes")
jq -n --arg body "$section

Evidence: https://github.com/owner/repo/issues/9#issuecomment-123" '[[{tag_name:"v0.1.0-alpha.1",name:"v0.1.0-alpha.1",prerelease:true,draft:false,body:$body}]]' > "$FIXTURES/releases"
valid published
jq -e --slurpfile releases "$FIXTURES/releases" '.release_body == $releases[0][0][0].body' "$tmp/out" >/dev/null
printf '%s\n' "$pin" > "$FIXTURES/trunk"
valid published
cp "$FIXTURES/releases" "$tmp/published"
printf '[[]]\n' > "$FIXTURES/releases"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/published" "$FIXTURES/releases"
printf '%s\n' "$sha" > "$FIXTURES/trunk"
mutate '.[0][0].prerelease=false' releases
invalid trunk "$sha" v0.1.0-alpha.1 123
mutate '.[0][0].prerelease=true' releases
mutate '.body |= (fromjson | .tag="v0.1.0-alpha.2" | tojson)' comment
awk '/^## \[0.1.0-alpha.1\]/{print "## [0.1.0-alpha.2] - 2026-12-30\n### Fixed\n- Correct response ([#7](https://github.com/owner/repo/pull/7)).\n"} {print}' "$tmp/notes" > "$FIXTURES/changelog"
run trunk "$sha" v0.1.0-alpha.2 123 || { cat "$tmp/err" >&2; exit 1; }
jq -e '.status == "new"' "$tmp/out" >/dev/null
printf '%s\trefs/tags/v0.1.0-alpha.3\n' "$sha" >> "$FIXTURES/refs"
invalid trunk "$sha" v0.1.0-alpha.2 123
printf 'preview-release-input acceptance: passed\n'
