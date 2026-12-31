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
for tool in "$blood" curl dpkg-deb jq lsof timeout "${CONTAINER_ENGINE:-docker}"; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 2; }
done
umask 077
work=$(mktemp -d /tmp/bap.XXXXXXXX)
app_pid= proxy_pid=
BLOODAPI_PROTECTED_TICKETS=1
. "$here/issuer.sh"
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    [ -z "$proxy_pid" ] || kill "$proxy_pid" 2>/dev/null || :
    [ -z "$app_pid" ] || kill "$app_pid" 2>/dev/null || :
    issuer_stop || result=1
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
(cd "$root" && "$blood" --frozen build bloodapi.main -o "$work/protected-listener")
"$work/protected-listener" "$work/app.sock" 'http://hydra:4444/' >"$work/app.log" 2>&1 & app_pid=$!
n=0
until [ -S "$work/app.sock" ]; do
    if ! kill -0 "$app_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/app.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
issuer_start
proxy_port=$("$work/listener" free-port 2>&1)
sh "$here/protected-gateway-nginx.sh" "$work/app.sock" "$proxy_port" "$decision_url" > "$work/nginx.conf"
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
request() {
    curl --noproxy '*' -sS --max-time 3 -o "$work/body" -w '%{http_code}' "$@"
}
test "$(request "$edge/health/live")" = 200
test "$(request -H 'X-BloodAPI-Subject: agent-demo' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H 'Authorization: Bearer invalid-synthetic-token' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H "@$work/auth.header" -H 'X-BloodAPI-Subject: forged' "$edge/tenants/one/tickets/1")" = 200
jq -e '.id == 1 and .title == "First" and .revision == 1' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets?offset=0&limit=10")" = 200
jq -e '.tickets | length == 3' "$work/body" >/dev/null
test "$(request -H 'Content-Type: application/json' -d '{"title":"Denied"}' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"title":"Changed"}' "$edge/tenants/one/tickets/1")" = 200
jq -e '.title == "Changed" and .revision == 2' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" "$edge/tenants/two/tickets/1")" = 404
issuer_suspend_verifier
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets/1")" = 503
echo 'PASS protected gateway read/list/update, forged and missing credentials, tenant scope and verifier outage'
