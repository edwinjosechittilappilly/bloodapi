#!/bin/sh
# Qualify a reviewed trunk commit as an independent Git consumer.
set -eu
fail() { printf 'preview consumer: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 2 ] || fail 'usage: qualify-preview-consumer.sh FULL_SHA BLOOD_ARCHIVE'
sha=$1
[ "${#sha}" -eq 40 ] && case "$sha" in *[!0-9a-f]*) false;; *) true;; esac || fail 'candidate must be a full lowercase commit SHA'
archive=$2
case "$archive" in /*) ;; *) archive=$(pwd)/$archive;; esac
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(/usr/bin/mktemp -d /tmp/bloodapi-consumer.XXXXXXXX)
/bin/mkdir -p "$work/home" "$work/tmp" "$work/cache" "$work/config"
# Neither tools nor their subprocesses inherit the caller's Git, Blood or proxy settings.
exec /usr/bin/env -i \
    PATH=/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin \
    HOME="$work/home" TMPDIR="$work/tmp" XDG_CACHE_HOME="$work/cache" \
    XDG_CONFIG_HOME="$work/config" LC_ALL=C GIT_CONFIG_NOSYSTEM=1 \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0 \
    /bin/sh -s -- "$sha" "$archive" "$script_dir" "$work" <<'QUALIFY'
set -eu
fail() { printf 'preview consumer: %s\n' "$*" >&2; exit 1; }
sha=$1 archive=$2 script_dir=$3 work=$4
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
cp "$archive" "$work/archive.tar.gz"
sh "$script_dir/blood-candidate.sh" verify "$work/archive.tar.gz"
repo=https://github.com/edwinjosechittilappilly/bloodapi.git
check_trunk() {
    remote=$(git ls-remote --exit-code "$repo" refs/heads/trunk) || fail 'cannot resolve remote trunk'
    [ "$remote" = "$(printf '%s\trefs/heads/trunk' "$sha")" ] || fail 'candidate is not the current remote trunk commit'
}
check_trunk
mkdir "$work/toolchain"
tar -xzf "$work/archive.tar.gz" -C "$work/toolchain"
blood=$work/toolchain/blood
BLOOD_STD_STORE=$work/toolchain/std-store
export BLOOD_STD_STORE BLOOD_TOOLCHAIN=local BLOOD_TOOLCHAIN_AUTO=0
[ -x "$blood" ] && [ -f "$BLOOD_STD_STORE/sysroot.k2" ] || fail 'archive lacks compiler or bundled store'
tag=$(sh "$script_dir/blood-candidate.sh" tag)
version=$("$blood" -V)
case "$version" in "blood ${tag#v}"|"blood ${tag#v} "*) ;; *) fail "unexpected compiler version: $version";; esac
git clone --quiet --no-checkout --single-branch --branch trunk "$repo" "$work/source"
[ "$(git -C "$work/source" rev-parse refs/remotes/origin/trunk)" = "$sha" ] || fail 'trunk changed during checkout'
git -C "$work/source" checkout --quiet --detach "$sha"
[ "$(git -C "$work/source" rev-parse HEAD)" = "$sha" ] || fail 'checkout mismatch'
cp -R "$work/source/examples/hello-ticket" "$work/consumer"
cd "$work/consumer"
git init -q
# Replace only the reviewed example's one Git revision, not its dependency URL.
url='https://github.com/edwinjosechittilappilly/bloodapi.git'
[ "$(grep -c "name: \"bloodapi\", source: .Git { url: \"$url\", rev: \"[0-9a-f]*\" }" package.blood)" -eq 1 ] || fail 'unexpected BloodAPI dependency manifest'
sed "s|\(name: \"bloodapi\", source: .Git { url: \"$url\", rev: \"\)[0-9a-f]*\"|\1$sha\"|" package.blood > "$work/package.blood"
mv "$work/package.blood" package.blood
rm package.lock
"$blood" pkg lock
"$blood" pkg fetch
locked=$(awk '/LockedDep \{/ { name=""; commit="" } /name: "bloodapi"/ { name="bloodapi" } /commit: "/ { x=$0; sub(/^.*commit: "/,"",x); sub(/".*$/,"",x); commit=x } /^    }/ { if (name=="bloodapi") print commit }' package.lock)
[ "$locked" = "$sha" ] || fail 'locked BloodAPI commit does not match candidate'
cp package.lock "$work/consumer.lock"
"$blood" --frozen build hello_ticket.main -o "$work/hello-ticket"
cmp -s package.lock "$work/consumer.lock" || fail 'frozen build changed package.lock'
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
done
check_trunk
printf 'PASS clean Hello Ticket consumer at %s\n' "$sha"
QUALIFY
