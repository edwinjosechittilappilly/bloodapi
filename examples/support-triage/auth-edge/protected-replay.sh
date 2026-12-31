#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
blood=${BLOOD:-blood}
if [ "$(id -u)" = 0 ] || [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] || [ ! -r /etc/os-release ]; then
    echo 'Protected replay requires an unprivileged Ubuntu 24.04 x86-64 host' >&2; exit 2
fi
. /etc/os-release
if [ "${ID:-}" != ubuntu ] || [ "${VERSION_ID:-}" != 24.04 ]; then
    echo 'Protected replay requires Ubuntu 24.04 x86-64' >&2; exit 2
fi
for tool in "$blood" curl dpkg-deb jq lsof sudo timeout "${CONTAINER_ENGINE:-docker}"; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 2; }
done
umask 077
work=$(mktemp -d /tmp/bap.XXXXXXXX)
app_pid= proxy_pid= socket= peer_binary=
BLOODAPI_PROTECTED_TICKETS=1
. "$here/issuer.sh"
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    [ -z "$proxy_pid" ] || kill "$proxy_pid" 2>/dev/null || :
    [ -z "$app_pid" ] || kill "$app_pid" 2>/dev/null || :
    [ -z "$app_pid" ] || wait "$app_pid" 2>/dev/null || :
    issuer_stop || result=1
    [ -z "$peer_binary" ] || rm -f "$peer_binary"
    if [ -n "$socket" ] && [ -d "${socket%/*}" ]; then
        rm -f "$socket"
        rmdir "${socket%/*}" || result=1
    fi
    rm -rf "$work"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
sh "$here/nginx-package.sh" "$work/nginx.deb"
dpkg-deb -x "$work/nginx.deb" "$work/nginx-root"
nginx=$work/nginx-root/usr/sbin/nginx
"$nginx" -V 2>&1 | grep -q -- --with-http_auth_request_module || { echo 'Pinned nginx lacks auth_request' >&2; exit 2; }
(cd "$here" && "$blood" pkg fetch && "$blood" --frozen build gateway_fixture.main -o "$work/listener")
# The opt-in FFI provider is staged beside the current library; the committed
# workspace and the library's package permissions remain unchanged.
stage=$work/stage
mkdir -p "$stage/fixture"
cp "$root/package.blood" "$root/package.lock" "$stage/"
cp -R "$root/src" "$stage/src"
cp "$here/private-listener/"*.blood "$stage/fixture/"
sed 's/members: \["\."\]/members: [".", "fixture"]/' "$root/workspace.blood" > "$stage/workspace.blood"
(cd "$stage" && "$blood" --frozen build protected_listener.main -o "$work/protected-listener")
cat > "$stage/fixture/unprovided.blood" <<'EOF'
namespace unprovided
pub fn main() -> u8 {
    provide { std.sys.Host } {
        let outcome: Option<()> = try bloodapi.run_protected_ticket_fixture("issuer")
        if outcome is .Some { 0u8 } else { 1u8 }
    }
}
EOF
if (cd "$stage" && "$blood" --frozen build unprovided.main -o "$work/unprovided") >"$work/refusal.log" 2>&1; then
    echo 'Protected fixture built without its private directory capability' >&2; exit 1
fi
grep -q 'ProtectedSocketDirectory' "$work/refusal.log"
rm "$stage/fixture/unprovided.blood"
mkdir "$work/public" "$work/wrong-owner"
chmod 777 "$work/public"
sudo -n chown nobody "$work/wrong-owner"
ln -s "$work/public" "$work/link"
for override in "$work/public/app.sock" "$work/wrong-owner/app.sock" "$work/link/app.sock"; do
    if "$work/protected-listener" 'http://hydra:4444/' "$override" >"$work/rejected.log" 2>&1; then
        echo 'Listener accepted a caller-supplied socket path' >&2; exit 1
    fi
    test ! -e "$override"
done
TMPDIR="$work/public" "$work/protected-listener" 'http://hydra:4444/' >"$work/app.log" 2>&1 & app_pid=$!
n=0
until grep -q '^UNIX /tmp/bloodapi-[0-9a-f]*/app.sock$' "$work/app.log"; do
    if ! kill -0 "$app_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/app.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
socket=$(sed -n 's/^UNIX //p' "$work/app.log")
test -S "$socket"
test "$(stat -c '%a' "${socket%/*}")" = 700
peer_binary=$(mktemp /tmp/bap-peer.XXXXXXXX)
install -m 755 "$work/listener" "$peer_binary"
test "$("$peer_binary" check-unix-permission "$socket" 2>&1)" = UNIX_CONNECTED
test "$(timeout 3 sudo -n -u nobody "$peer_binary" check-unix-permission "$socket" 2>&1)" = UNIX_PERMISSION_DENIED
# A malformed value remains a present forbidden header even when it is not UTF-8.
invalid_header=$(printf 'X-Forwarded-User: \377')
status=$(curl --noproxy '*' --unix-socket "$socket" -sS --max-time 3 -o /dev/null -w '%{http_code}' \
    -H 'X-BloodAPI-Subject: agent-demo' -H "$invalid_header" http://localhost/tenants/one/tickets/1)
test "$status" = 401
issuer_start
proxy_port=$("$work/listener" free-port 2>&1)
sh "$here/protected-gateway-nginx.sh" "$socket" "$proxy_port" "$decision_url" > "$work/nginx.conf"
"$nginx" -p "$work/" -c "$work/nginx.conf" -g 'daemon off;' >"$work/nginx.log" 2>&1 & proxy_pid=$!
n=0
until lsof -nP -a -p "$proxy_pid" -iTCP@127.0.0.1:"$proxy_port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; do
    if ! kill -0 "$proxy_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/nginx.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
edge=http://127.0.0.1:$proxy_port
client_secret=fixture-protected-secret-only
curl --noproxy '*' -fsS --max-time 10 -H 'Content-Type: application/json' \
    -d "{\"client_id\":\"agent-demo\",\"client_secret\":\"$client_secret\",\"grant_types\":[\"client_credentials\"],\"response_types\":[\"token\"],\"scope\":\"tickets:read\",\"audience\":[\"tickets\"],\"token_endpoint_auth_method\":\"client_secret_basic\"}" \
    "$issuer_admin/admin/clients" > "$work/client.json"
curl --noproxy '*' -fsS --max-time 10 -u "agent-demo:$client_secret" \
    -d 'grant_type=client_credentials&scope=tickets%3Aread&audience=tickets' \
    "$issuer_api/oauth2/token" > "$work/token.json"
token=$(jq -er '.access_token | select(type == "string" and length > 0)' "$work/token.json")
printf 'Authorization: Bearer %s\n' "$token" > "$work/auth.header"
# Directly observe distinct decisions for the same route; the gateway also
# compares this verifier-written marker with the original client method.
for method in GET POST; do
    status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -D "$work/decision.headers" -w '%{http_code}' \
        -H "@$work/auth.header" -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
        -H 'X-Forwarded-Uri: /tenants/one/tickets/1' -H "X-Forwarded-Method: $method" "$decision_url")
    test "$status" = 200
    grep -iq "^X-BloodAPI-Decision-Method: $method$(printf '\r')\$" "$work/decision.headers"
done
request() {
    curl --noproxy '*' -sS --max-time 3 -o "$work/body" -w '%{http_code}' "$@"
}
test "$(request "$edge/health/live")" = 200
test "$(request "$edge/health/ready")" = 200
test "$(request -H 'X-BloodAPI-Subject: agent-demo' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H 'Authorization: Bearer invalid-synthetic-token' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H "@$work/auth.header" -H 'X-BloodAPI-Subject: forged' "$edge/tenants/one/tickets/1")" = 200
jq -e '.id == 1 and .title == "First" and .revision == 1' "$work/body" >/dev/null
test "$(request --path-as-is -H "@$work/auth.header" "$edge/tenants/one/tickets/%31")" = 200
jq -e '.id == 1 and .title == "First" and .revision == 1' "$work/body" >/dev/null
test "$(curl --noproxy '*' -sS --max-time 3 -I -o /dev/null -w '%{http_code} %{size_download}' \
    -H "@$work/auth.header" "$edge/tenants/one/tickets/1")" = '200 0'
test "$(curl --noproxy '*' -sS --max-time 3 -I -o /dev/null -w '%{http_code} %{size_download}' \
    "$edge/tenants/one/tickets/1")" = '401 0'
test "$(request -H "@$work/auth.header" "$edge/tenants")" = 404
test "$(request -H "@$work/auth.header" "$edge/tenants/")" = 404
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets?offset=0&limit=10")" = 200
jq -e '.tickets | length == 3' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" "$edge/tenants/one/unknown")" = 404
test "$(request -H "@$work/auth.header" -X DELETE "$edge/tenants/one/tickets/1")" = 405
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets/not-a-number")" = 422
test "$(request -H 'Content-Type: application/json' -d '{"title":"Denied"}' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"title":"Changed"}' "$edge/tenants/one/tickets/1")" = 200
jq -e '.title == "Changed" and .revision == 2' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" "$edge/tenants/two/tickets/1")" = 404
issuer_suspend_verifier
test "$(request "$edge/tenants")" = 404
test "$(request "$edge/tenants/")" = 404
test "$(request "$edge/health/live")" = 200
test "$(request "$edge/health/ready")" = 503
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets/1")" = 503
kill -TERM "$app_pid"
wait "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
echo 'PASS protected gateway read/list/update, forged and missing credentials, tenant scope, verifier outage and SIGTERM cleanup'
