#!/bin/sh
# Compare a migrated snapshot as an independent Git consumer; not a preview gate.
set -eu
fail() { printf 'migrated consumer: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 3 ] || fail 'usage: qualify-migrated-consumer.sh BLOOD_BIN GIT_SOURCE FULL_SHA'
case "$1" in /*) blood=$1 ;; *) blood=$(pwd)/$1 ;; esac
case "$2" in /*) source=$2 ;; *) source=$(pwd)/$2 ;; esac
sha=$3
[ "${#sha}" -eq 40 ] && case "$sha" in *[!0-9a-f]*) false;; *) true;; esac || fail 'candidate must be a full lowercase commit SHA'
[ -x "$blood" ] || fail 'compiler is not executable'
[ -e "$source" ] || fail 'Git source does not exist'
tools=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
work=$(/usr/bin/mktemp -d /tmp/bloodapi-migrated-consumer.XXXXXXXX)
/bin/mkdir -p "$work/home" "$work/tmp" "$work/cache" "$work/config"
exec /usr/bin/env -i \
    PATH=/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin \
    HOME="$work/home" TMPDIR="$work/tmp" XDG_CACHE_HOME="$work/cache" \
    XDG_CONFIG_HOME="$work/config" BLOOD_CACHE_DIR="$work/cache/blood" \
    BLOOD_PKG_CACHE="$work/cache/packages" BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0 \
    LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0 \
    /bin/sh -s -- "$blood" "$source" "$sha" "$work" "$tools" <<'QUALIFY'
set -eu
fail() { printf 'migrated consumer: %s\n' "$*" >&2; exit 1; }
blood=$1 source=$2 sha=$3 work=$4 tools=$5
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
# The caller verifies the compiler archive. Keep its bundled store, not the caller's cache.
BLOOD_STD_STORE=$(dirname "$blood")/std-store
export BLOOD_STD_STORE
[ -f "$BLOOD_STD_STORE/sysroot.k2" ] || fail 'compiler has no adjacent bundled standard-library store'
version=$("$blood" -V)
case "$version" in
    'blood 0.0.25'|'blood 0.0.25 '*) compiler_version=0.0.25 ;;
    'blood 0.0.26'|'blood 0.0.26 '*) compiler_version=0.0.26 ;;
    'blood 0.0.28'|'blood 0.0.28 '*) compiler_version=0.0.28 ;;
    'blood 0.0.29'|'blood 0.0.29 '*) compiler_version=0.0.29 ;;
    'blood 0.0.30'|'blood 0.0.30 '*) compiler_version=0.0.30 ;;
    *) fail "unsupported Blood compiler: $version" ;;
esac
# Fetch the requested object into a new bare repository, including detached snapshots.
git init -q --bare "$work/source.git"
git -C "$work/source.git" fetch -q --no-tags "$source" "$sha" || fail 'cannot fetch requested commit from Git source'
[ "$(git -C "$work/source.git" rev-parse 'FETCH_HEAD^{commit}')" = "$sha" ] || fail 'fetched commit differs from requested commit'
git -C "$work/source.git" update-ref refs/heads/candidate "$sha"
mkdir "$work/fixture"
git -C "$work/source.git" archive "$sha" examples/hello-ticket | tar -xf - -C "$work/fixture"
mv "$work/fixture/examples/hello-ticket" "$work/consumer"
cd "$work/consumer"
# Make the fixture independent of any outer checkout. Its caches remain siblings.
git init -q
url='https://github.com/edwinjosechittilappilly/bloodapi.git'
local_url="file://$work/source.git"
[ "$(grep -c "name: \"bloodapi\", source: .Git { url: \"$url\", rev: \"[0-9a-f]*\" }" package.blood)" -eq 1 ] || fail 'unexpected Hello Ticket Git dependency'
sed "s|\(name: \"bloodapi\", source: .Git { url: \"\)$url\(\", rev: \"\)[0-9a-f]*\"|\1$local_url\2$sha\"|" package.blood > "$work/package.blood"
mv "$work/package.blood" package.blood
# The historical 0.0.26 rehearsal leaves the repository's example at 0.0.25.
# Other replays require the tracked example to name the selected compiler.
if [ "$compiler_version" = 0.0.26 ]; then
    [ "$(grep -Ec '^[[:space:]]*toolchain: "0\.0\.25"[[:space:]]*$' package.blood)" -eq 1 ] || fail 'unexpected historical Hello Ticket toolchain pin'
    sed 's/^\([[:space:]]*toolchain: "\)0\.0\.25"/\10.0.26"/' package.blood > "$work/package.blood"
    mv "$work/package.blood" package.blood
fi
check_toolchain() {
    awk -v version="$compiler_version" '
        /^[[:space:]]*toolchain:/ {
            count++; line=$0; sub(/^[[:space:]]*/, "", line); sub(/[[:space:]]*$/, "", line)
            if (line != "toolchain: \"" version "\"") bad=1
        }
        END { if (count != 1 || bad) exit 1 }
    ' package.blood || fail 'Hello Ticket toolchain does not match compiler'
}
check_toolchain
rm -f package.lock
"$blood" pkg lock
"$blood" pkg fetch
check_toolchain
sh "$tools/check-official-compiler-locks.sh" --compiler "$compiler_version" --set http package.lock
# Check both URL and commit in the same lock entry, exactly once.
awk -v expected_url="$local_url" -v expected_sha="$sha" '
    /LockedDep \{/ { name=""; url=""; commit="" }
    /name: "/ { x=$0; sub(/^.*name: "/,"",x); sub(/".*$/,"",x); name=x }
    /url: "/ { x=$0; sub(/^.*url: "/,"",x); sub(/".*$/,"",x); url=x }
    /commit: "/ { x=$0; sub(/^.*commit: "/,"",x); sub(/".*$/,"",x); commit=x }
    /^    }/ { if (name=="bloodapi") { count++; if (url!=expected_url || commit!=expected_sha) bad=1 } }
    END { if (count!=1 || bad) exit 1 }
' package.lock || fail 'lock does not contain exactly the requested Git URL and commit'
cp package.lock "$work/locked"
"$blood" --frozen build hello_ticket.main -o "$work/hello-ticket"
cmp -s package.lock "$work/locked" || fail 'frozen build changed package.lock'
check_toolchain
"$work/hello-ticket" > "$work/server.out" 2> "$work/server.err" &
pid=$!
port=
for attempt in $(seq 1 100); do
    port=$(sed -n 's/^Listening on http:\/\/127\.0\.0\.1:\([0-9][0-9]*\)$/\1/p' "$work/server.err")
    [ -z "$port" ] || break
    kill -0 "$pid" 2>/dev/null || { cat "$work/server.err" >&2; fail 'server exited before listening'; }
    sleep 0.1
done
[ -n "$port" ] || fail 'server did not start'
for kind in valid invalid; do
    case "$kind" in valid) data='{"title":"Printer jam"}'; status=201;; invalid) data='{"title":42}'; status=422;; esac
    actual=$(curl --silent --show-error --max-time 5 -D "$work/$kind.headers" -o "$work/$kind.body" -w '%{http_code}' -H 'Content-Type: application/json' -H 'X-Request-Id: 12345678901234567890123456789012' --data "$data" "http://127.0.0.1:$port/tickets") || fail "$kind request failed"
    [ "$actual" = "$status" ] || fail "$kind status was $actual, expected $status"
    ids=$(awk 'tolower($1)=="x-request-id:" {gsub("\r", "", $2); print $2}' "$work/$kind.headers")
    [ "${#ids}" -eq 32 ] && printf '%s\n' "$ids" | grep -Eq '^[0-9a-f]{32}$' || fail "$kind response has missing, duplicate or invalid request ID"
    [ "$ids" != 12345678901234567890123456789012 ] || fail 'server trusted forged request ID'
    if [ "$kind" = valid ]; then
        jq -e '. == {"title":"Printer jam","status":"received"}' "$work/$kind.body" >/dev/null || fail 'unexpected receipt'
    else
        content_type=$(awk 'tolower($1)=="content-type:" {gsub("\r", "", $2); print tolower($2)}' "$work/$kind.headers")
        [ "$content_type" = application/problem+json ] || fail 'unexpected problem content type'
        jq -e --arg id "$ids" '. == {"type":"urn:bloodapi:problem:invalid-input","title":"Unprocessable Content","status":422,"requestId":$id,"errors":[{"code":"invalid_type","pointer":"/title"}]}' "$work/$kind.body" >/dev/null || fail 'unexpected validation problem'
    fi
    printf 'PASS consumer %s HTTP %s; regenerated request ID and response body verified\n' "$kind" "$actual"
done
printf 'PASS clean migrated Hello Ticket Git consumer at %s (%s)\n' "$sha" "$version"
QUALIFY
