#!/bin/sh
# Focused, offline acceptance: sh tools/test-preview-release-input.sh
set -eu
here=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/preview-test.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
real_git=$(command -v git)
# A configured fetch refspec must not move a local release tag.
"$real_git" init -q "$tmp/source"
"$real_git" -C "$tmp/source" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m first
old=$("$real_git" -C "$tmp/source" rev-parse HEAD)
"$real_git" -C "$tmp/source" -c user.name=Fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m second
"$real_git" -C "$tmp/source" branch trunk
"$real_git" init -q "$tmp/consumer"
"$real_git" -C "$tmp/consumer" remote add origin "$tmp/source"
"$real_git" -C "$tmp/consumer" fetch -q origin "$old"
"$real_git" -C "$tmp/consumer" tag v0.1.0-alpha.1 FETCH_HEAD
"$real_git" -C "$tmp/consumer" config --replace-all remote.origin.fetch '+refs/heads/trunk:refs/tags/v0.1.0-alpha.1'
"$real_git" -C "$tmp/consumer" fetch -q --no-tags --refmap= origin refs/heads/trunk
[ "$("$real_git" -C "$tmp/consumer" rev-parse refs/tags/v0.1.0-alpha.1)" = "$old" ] || { echo 'fetch moved release tag' >&2; exit 1; }
mkdir "$tmp/bin" "$tmp/data"
export FIXTURES="$tmp/data" PATH="$tmp/bin:$PATH"
sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
pin=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
cat > "$tmp/bin/git" <<'GIT'
#!/bin/sh
case "$1" in
 remote) printf 'https://github.com/owner/repo.git\n';;
 fetch) [ "$*" = 'fetch --no-tags --refmap= origin refs/heads/trunk' ];;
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
 'api repos/anomalyco/blood/git/ref/tags/v0.0.25') cat "$FIXTURES/upstream";;
 'api repos/anomalyco/blood/git/tags/'*) cat "$FIXTURES/annotated";;
 'api --paginate') cat "$FIXTURES/releases";;
 *) printf 'unexpected gh call: %s\n' "$*" >&2; exit 1;;
esac
GH
chmod +x "$tmp/bin/git" "$tmp/bin/gh"
printf '%s\n' "$sha" > "$FIXTURES/trunk"
printf 'yes\n' > "$FIXTURES/ancestor"
printf 'Lock {\n    LockedDep {\n      name: "http"\n      url: "https://github.com/anomalyco/blood.git"\n      ref: "refs/tags/v0.0.25"\n      commit: "%s"\n    }\n}\n' "$pin" > "$FIXTURES/lock"
jq -n --arg pin "$pin" '{object:{type:"commit",sha:$pin}}' > "$FIXTURES/upstream"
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
cp "$FIXTURES/lock" "$tmp/lock"
sed 's@github.com/anomalyco/blood.git@github.com/evil/blood.git@' "$tmp/lock" > "$FIXTURES/lock"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/lock" "$FIXTURES/lock"
sed '/url: /p' "$tmp/lock" > "$FIXTURES/lock"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/lock" "$FIXTURES/lock"
cp "$FIXTURES/upstream" "$tmp/upstream"
jq -n --arg sha "$sha" '{object:{type:"commit",sha:$sha}}' > "$FIXTURES/upstream"
invalid trunk "$sha" v0.1.0-alpha.1 123
jq -n '{object:{type:"commit",sha:"bad"}}' > "$FIXTURES/upstream"
invalid trunk "$sha" v0.1.0-alpha.1 123
jq -n --arg sha "$sha" '{object:{type:"tag",sha:$sha}}' > "$FIXTURES/upstream"
cp "$tmp/upstream" "$FIXTURES/annotated"
valid new
cp "$FIXTURES/upstream" "$FIXTURES/annotated"
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/upstream" "$FIXTURES/upstream"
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
mutate '.body |= (fromjson | .evidence.C01="  TBD  " | tojson)' comment
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/original" "$FIXTURES/comment"
mutate '.body |= (fromjson | .security="  placeholder  " | tojson)' comment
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
printf '\n<!-- ignored\n## [0.1.0-alpha.1] - 2026-12-29\n-->\n' >> "$FIXTURES/changelog"
valid new
cat > "$FIXTURES/changelog" <<'NOTES'
# Changelog
## [Unreleased]
## [0.1.0-alpha.1] - 2026-12-29
<!--
- Hidden support ([#7](https://github.com/owner/repo/pull/7)).
-->
NOTES
invalid trunk "$sha" v0.1.0-alpha.1 123
cat > "$FIXTURES/changelog" <<'NOTES'
# Changelog
## [Unreleased]
## [0.1.0-alpha.1] - 2026-12-29
- Visible change. <!-- https://github.com/owner/repo/pull/7 -->
NOTES
invalid trunk "$sha" v0.1.0-alpha.1 123
cp "$tmp/notes" "$FIXTURES/changelog"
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
