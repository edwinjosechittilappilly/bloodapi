#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$tmp/bin" "$tmp/repo/tools"
cp "$root/tools/blood-candidate-discovery.sh" "$tmp/repo/tools/"
printf '#!/bin/sh\nprintf "v0.0.25\\n"\n' > "$tmp/repo/tools/blood-candidate.sh"
root=$tmp/repo
export FIXTURE_DIR=$tmp
export PATH="$tmp/bin:$PATH"
export SOURCE_SHA=2222222222222222222222222222222222222222
printf '#!/bin/sh\nprintf "%%s\\n" "$SOURCE_SHA"\n' > "$tmp/bin/git"
chmod +x "$tmp/bin/git"
cat > "$tmp/bin/gh" <<'MOCK'
#!/bin/sh
set -eu
linux=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
macos=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
sha=1111111111111111111111111111111111111111
manifest=$FIXTURE_DIR/SHA256SUMS.txt
printf '%s  blood-0.0.26-linux-x86_64.tar.gz\n%s  blood-0.0.26-macos-arm64.tar.gz\n' "$linux" "$macos" > "$manifest"
checksum=$(shasum -a 256 "$manifest" | awk '{print $1}')
case "$1 $2" in
  'api --paginate')
    case "$4" in
      *anomalyco/blood/releases*)
        case "$CASE" in signal-*) kill -"${CASE#signal-}" "$DISCOVERY_PID"; exit 1 ;; esac
        if [ "$CASE" = unavailable ]; then exit 1; fi
        if [ "$CASE" = none ]; then
          printf '[[{"tag_name":"v0.0.9","draft":false,"published_at":"date"},{"tag_name":"v0.0.25-rc.1","draft":false,"published_at":"date"}]]\n'
        elif [ "$CASE" = prerelease ]; then
          printf '[[{"tag_name":"v0.0.26-rc.2","draft":false,"published_at":"date","assets":[]},{"tag_name":"v0.0.26-rc.10","draft":false,"published_at":"date","assets":[]}]]\n'
        else
          [ "$CASE" != mismatch ] || linux=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
          jq -n --arg linux "$linux" --arg macos "$macos" --arg checksum "$checksum" '[[{"tag_name":"v0.0.26-rc.2","draft":false,"published_at":"date"},{"tag_name":"v0.0.26","draft":false,"published_at":"date","html_url":"https://example.test/release","assets":[{"name":"blood-0.0.26-linux-x86_64.tar.gz","state":"uploaded","size":1,"digest":("sha256:"+$linux)},{"name":"blood-0.0.26-macos-arm64.tar.gz","state":"uploaded","size":1,"digest":("sha256:"+$macos)},{"name":"SHA256SUMS.txt","state":"uploaded","size":1,"digest":("sha256:"+$checksum)}]}]]'
        fi ;;
      */actions/workflows\?*)
        case "$CASE" in
          evaluated|dispatch|bad-evidence|wrong-tuple|fork|pull-request|multiple-json|empty-json|wrong-branch|wrong-head|wrong-workflow|incomplete|cancelled|second-attempt|second-success|stale-artifact|wrong-run-id|wrong-attempt|wrong-result|extra-field|old-schema|rerun-started|rerun-conclusion) printf '[{"workflows":[{"id":10,"path":".github/workflows/blood-candidate-qualification.yml"}]}]\n' ;;
          *) printf '[{"workflows":[]}]\n' ;;
        esac ;;
      */actions/workflows/10/runs*)
        repo=example/repo; event=schedule; branch=trunk; head=$SOURCE_SHA; workflow=10; status=completed; conclusion=failure
        [ "$CASE" != fork ] || repo=attacker/repo
        [ "$CASE" != pull-request ] || event=pull_request
        [ "$CASE" != dispatch ] || event=workflow_dispatch
        [ "$CASE" != wrong-branch ] || branch=other
        [ "$CASE" != wrong-head ] || head=3333333333333333333333333333333333333333
        [ "$CASE" != wrong-workflow ] || workflow=11
        [ "$CASE" != incomplete ] || status=in_progress
        [ "$CASE" != cancelled ] || conclusion=cancelled
        [ "$CASE" != second-success ] || conclusion=success
        jq -n --arg sha "$head" --arg repo "$repo" --arg event "$event" --arg branch "$branch" --argjson workflow "$workflow" --arg status "$status" --arg conclusion "$conclusion" '[{"workflow_runs":[{"id":20,"run_attempt":2,"workflow_id":$workflow,"head_branch":$branch,"head_sha":$sha,"head_repository":{"full_name":$repo},"event":$event,"status":$status,"conclusion":$conclusion,"html_url":"https://example.test/run"}]}]' ;;
      */actions/runs/20/artifacts*)
        attempt=2
        [ "$CASE" != stale-artifact ] || attempt=1
        printf '[{"artifacts":[{"id":30,"name":"blood-candidate-qualification-attempt-%s","expired":false}]}]\n' "$attempt" ;;
      *) exit 1 ;;
    esac ;;
  'api repos/anomalyco/blood/git/ref/tags/v0.0.26'*) printf '{"type":"tag","sha":"%s"}\n' "$sha" ;;
  'api repos/anomalyco/blood/git/tags/'*) printf '{"type":"commit","sha":"%s"}\n' "$sha" ;;
  'api repos/example/repo/actions/artifacts/30/zip')
    [ "$CASE" != bad-evidence ] || exit 1
    [ "$CASE" != wrong-tuple ] || linux=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
    run_id=20; attempt=2; result=unqualified
    [ "$CASE" != wrong-run-id ] || run_id=21
    [ "$CASE" != wrong-attempt ] || attempt=1
    [ "$CASE" != wrong-result ] || result=qualified
    [ "$CASE" != second-success ] || result=qualified
    jq -n --arg source "$SOURCE_SHA" --arg sha "$sha" --arg linux "sha256:$linux" --arg macos "sha256:$macos" --arg run_id "$run_id" --arg attempt "$attempt" --arg result "$result" --arg case "$CASE" '{schema:(if $case == "old-schema" then 1 else 2 end),complete:true,run_id:$run_id,run_attempt:$attempt,source_sha:$source,baseline_pin:"0.0.25",candidate_version:"0.0.26",candidate_sha:$sha,digests:{"linux-x86_64":$linux,"macos-arm64":$macos},result:$result} + (if $case == "extra-field" then {extra:true} else {} end)' > "$FIXTURE_DIR/qualification.json"
    [ "$CASE" != multiple-json ] || printf 'false\n' >> "$FIXTURE_DIR/qualification.json"
    [ "$CASE" != empty-json ] || : > "$FIXTURE_DIR/qualification.json"
    (cd "$FIXTURE_DIR" && zip -q evidence.zip qualification.json)
    cat "$FIXTURE_DIR/evidence.zip" ;;
  'api repos/example/repo/actions/runs/20')
    status=completed; conclusion=failure; attempt=2
    [ "$CASE" != rerun-started ] || { status=in_progress; attempt=3; }
    [ "$CASE" != rerun-conclusion ] || conclusion=success
    [ "$CASE" != second-success ] || conclusion=success
    jq -n --arg status "$status" --arg conclusion "$conclusion" --argjson attempt "$attempt" '{id:20,run_attempt:$attempt,status:$status,conclusion:$conclusion}' ;;
  'release download') cp "$manifest" "${9}/SHA256SUMS.txt" ;;
  'repo view') printf '{"nameWithOwner":"example/repo","defaultBranchRef":{"name":"trunk"}}\n' ;;
  *) printf 'unexpected gh invocation: %s\n' "$*" >&2; exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gh"
for pair in none:no-new prerelease:new-unverified unavailable:source-unavailable mismatch:new-unverified evaluated:evaluated dispatch:evaluated second-attempt:evaluated second-success:evaluated stale-artifact:new-unverified wrong-run-id:new-unverified wrong-attempt:new-unverified wrong-result:new-unverified extra-field:source-unavailable old-schema:source-unavailable rerun-started:new-unverified rerun-conclusion:new-unverified wrong-tuple:new-unverified fork:new-unverified pull-request:new-unverified wrong-branch:new-unverified wrong-head:new-unverified wrong-workflow:new-unverified incomplete:new-unverified cancelled:new-unverified multiple-json:source-unavailable empty-json:source-unavailable bad-evidence:source-unavailable; do
    CASE=${pair%%:*}; export CASE
    expected=${pair#*:}
    result=$(/bin/sh "$root/tools/blood-candidate-discovery.sh")
    printf '%s' "$result" | jq -e --arg status "$expected" '.status == $status' >/dev/null || { printf '%s\n' "$result" >&2; exit 1; }
    if [ "$CASE" = prerelease ]; then
        printf '%s' "$result" | jq -e '.candidate.tag == "v0.0.26-rc.10" and .changelog == "https://blood-lang.org/changelog#v0.0.26-rc.10"' >/dev/null
    fi
    if [ "$CASE" = none ]; then
        printf '%s' "$result" | jq -e '.changelog == "https://blood-lang.org/changelog"' >/dev/null
    fi
    if [ "$CASE" = evaluated ]; then
        printf '%s' "$result" | jq -e '.candidate.source_sha == "1111111111111111111111111111111111111111" and .candidate.evidence.result == "unqualified"' >/dev/null
    fi
    printf '%s: %s\n' "$CASE" "$expected"
done
for pair in HUP:129 INT:130 TERM:143; do
    CASE=signal-${pair%%:*}; export CASE
    set +e
    /bin/sh "$root/tools/blood-candidate-discovery.sh" > "$tmp/signal-output"
    status=$?
    set -e
    [ "$status" -eq "${pair#*:}" ] || { printf '%s returned %s, expected %s\n' "$CASE" "$status" "${pair#*:}" >&2; exit 1; }
    [ ! -s "$tmp/signal-output" ] || { printf 'Discovery continued after %s\n' "$CASE" >&2; exit 1; }
    printf '%s: exit %s\n' "$CASE" "$status"
done
