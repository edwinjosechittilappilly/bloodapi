#!/bin/bash
set +x
set -euo pipefail

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
edge=$here/../auth-edge
blood=${BLOOD:-blood}
engine=${CONTAINER_ENGINE:-docker}
if [ "$(id -u)" = 0 ] || [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] || [ ! -r /etc/os-release ]; then
    echo 'Catalog replay requires an unprivileged Ubuntu 24.04 x86-64 host' >&2; exit 2
fi
. /etc/os-release
if [ "${ID:-}" != ubuntu ] || [ "${VERSION_ID:-}" != 24.04 ]; then
    echo 'Catalog replay requires Ubuntu 24.04 x86-64' >&2; exit 2
fi
for tool in "$blood" "$engine" clang curl dpkg-deb jq openssl sudo timeout lsof node; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 2; }
done
: "${PLAYWRIGHT_MODULE:?Set PLAYWRIGHT_MODULE to the absolute path of the Desk Playwright package}"
case $PLAYWRIGHT_MODULE in /*) ;; *) echo 'PLAYWRIGHT_MODULE must be absolute' >&2; exit 2;; esac
playwright_module=$PLAYWRIGHT_MODULE
umask 077
work=$(mktemp -d /tmp/bloodapi-catalog-work-XXXXXXXX)
# Native listeners require lowercase-only private directory names.
new_private() {
    local p=/tmp/bloodapi-catalog-$(openssl rand -hex 12)
    mkdir -m 700 "$p"
    printf '%s\n' "$p"
}
dir_a=$(new_private)
dir_b=$(new_private)
witness=$(new_private)
socket_a=$dir_a/app.sock socket_b=$dir_b/app.sock
app_log_a=$dir_a/app.log app_log_b=$dir_b/app.log
pg_cid= heartbeat_pid= proxy_a= proxy_b= peer_binary=
issuer_hydra= issuer_verifier= issuer_network=
. "$edge/issuer.sh"
. "$here/launch/fixture.sh"
cleanup() {
    local status=$?
    trap - EXIT HUP INT TERM
    for pid in "${heartbeat_pid:-}" "${proxy_a:-}" "${proxy_b:-}"; do
        if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; fi
    done
    for pid in "${heartbeat_pid:-}" "${proxy_a:-}" "${proxy_b:-}"; do
        if [ -n "$pid" ]; then wait "$pid" 2>/dev/null || :; fi
    done
    if [ -n "$pg_cid" ]; then timeout 20 "$engine" rm -fv "$pg_cid" >/dev/null 2>&1 || status=1; fi
    issuer_stop || status=1
    [ -z "$peer_binary" ] || rm -f "$peer_binary"
    rm -rf "$dir_a" "$dir_b" "$witness" "$work"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

sh "$here/build.sh" "$work/catalog-app"
mkdir -p "$work/listener-src"
cp "$edge/package.blood" "$edge/package.lock" "$edge/gateway-fixture.blood" "$work/listener-src/"
(cd "$work/listener-src" && "$blood" pkg fetch && "$blood" --frozen build gateway_fixture.main -o "$work/listener" && cmp package.lock "$edge/package.lock")
sh "$edge/nginx-package.sh" "$work/nginx.deb"
dpkg-deb -x "$work/nginx.deb" "$work/nginx-root"
nginx=$work/nginx-root/usr/sbin/nginx
"$nginx" -V 2>&1 | grep -q -- --with-http_auth_request_module || { echo 'Pinned nginx lacks auth_request' >&2; exit 1; }

# Exact official linux/amd64 manifest under the official 17.12 image index:
# https://github.com/docker-library/repo-info/blob/master/repos/postgres/remote/17.12.md
image=docker.io/library/postgres@sha256:6114b760ee2297b648beb51c25a7beb32c5096e4a7c20d9f74191a58f6206934
"$engine" pull "$image" >/dev/null
[ "$("$engine" image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" = linux/amd64 ]
cat > "$work/pg_hba.conf" <<'HBA'
local all postgres peer
host postgres catalog_app 127.0.0.1/32 trust
HBA
chmod 644 "$work/pg_hba.conf"
pg_cid=$("$engine" create --network none -e POSTGRES_HOST_AUTH_METHOD=trust \
    -v "$work/pg_hba.conf:/tmp/catalog-hba:ro" -v "$dir_a:$dir_a" -v "$dir_b:$dir_b" -v "$witness:$witness" \
    "$image" -c ssl=off -c listen_addresses=127.0.0.1 -c hba_file=/tmp/catalog-hba)
"$engine" start "$pg_cid" >/dev/null
pg() { timeout 8 "$engine" exec -i --user postgres "$pg_cid" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres postgres "$@"; }
for attempt in $(seq 1 100); do
    if pg -c 'select 1' > /dev/null 2>&1; then break; fi
    [ "$attempt" -lt 100 ] || { echo 'PostgreSQL startup failed' >&2; exit 1; }
    sleep .1
done
[ "$(pg -c 'show server_version_num')" = 170012 ]
pg < "$here/sql/001-authority.sql"
pg < "$here/sql/002-cache.sql"
for check in authority-check cache-check cache-bounds-check; do
    printf 'PG witness: %s\n' "$check"
    pg < "$here/sql/$check.sql" >/dev/null
done
catalog_primary=$(pg -c 'select catalog.authority_identity()')
[ -n "$catalog_primary" ] || { echo 'Missing primary identity' >&2; exit 1; }
"$engine" cp "$work/catalog-app" "$pg_cid:/tmp/catalog-app"
"$engine" exec "$pg_cid" chmod 755 /tmp/catalog-app
# Numeric ownership must map unchanged across the container boundary.
uid=$(id -u); gid=$(id -g)
[ "$("$engine" exec --user "$uid:$gid" "$pg_cid" id -u)" = "$uid" ]
"$engine" exec --user "$uid:$gid" "$pg_cid" test -w "$dir_a"
"$engine" exec --user "$uid:$gid" "$pg_cid" test -w "$dir_b"
"$engine" exec --user "$uid:$gid" "$pg_cid" test -w "$witness"
boot_now() { timeout 3 "$engine" exec --user "$uid:$gid" "$pg_cid" /tmp/catalog-app boottime 2>&1; }
catalog_epoch=catalog-$(openssl rand -hex 24)
start_catalog_clock

unset BLOODAPI_PROTECTED_CORE BLOODAPI_PROTECTED_MCP BLOODAPI_PROTECTED_PROMPTS BLOODAPI_PROTECTED_STREAMS BLOODAPI_PROTECTED_CACHE BLOODAPI_PROTECTED_PROMPT_STREAMS
BLOODAPI_PROTECTED_TICKETS=1
issuer_start
reader_subject=reader writer_subject=writer other_subject=bob
reader_auth=$work/reader.curl writer_auth=$work/writer.curl other_auth=$work/other.curl
make_credential "$reader_subject" "$reader_auth"
make_credential "$writer_subject" "$writer_auth"
make_credential "$other_subject" "$other_auth"
pg <<SQL >/dev/null
SET ROLE catalog_supervisor;
SELECT catalog.set_grant('$issuer_url','$reader_subject','one','triage','read');
SELECT catalog.set_grant('$issuer_url','$writer_subject','one','triage','write');
SELECT catalog.set_grant('$issuer_url','$other_subject','two','triage','write');
RESET ROLE;
SET ROLE catalog_app;
SELECT catalog.change_queue('$issuer_url','$writer_subject','one','triage','first');
SELECT catalog.change_queue('$issuer_url','$other_subject','two','triage','other');
SQL
for dir in "$dir_a" "$dir_b"; do
    barrier=
    [ "$dir" != "$dir_a" ] || barrier=$witness
    "$engine" exec -d --user "$uid:$gid" -e "BLOODAPI_CATALOG_EPOCH=$catalog_epoch" -e "BLOODAPI_CATALOG_PRIMARY=$catalog_primary" -e "BLOODAPI_CATALOG_WITNESS=$barrier" "$pg_cid" \
        sh -c 'echo $$ > "$1/app.pid"; exec /tmp/catalog-app serve "$1" "$2" 5432 > "$1/app.log" 2>&1' _ "$dir" "$issuer_url"
done
for attempt in $(seq 1 100); do
    [ -S "$socket_a" ] && [ -S "$socket_b" ] && break
    [ "$attempt" -lt 100 ] || { echo 'Catalog replicas failed to start' >&2; exit 1; }
    sleep .1
done
"$engine" exec "$pg_cid" sh -c 'test "$(readlink /proc/1/ns/time)" = "$(readlink /proc/$(cat "$1/app.pid")/ns/time)" && test "$(readlink /proc/1/ns/time)" = "$(readlink /proc/$(cat "$2/app.pid")/ns/time)"' _ "$dir_a" "$dir_b"
peer_binary=$(mktemp /tmp/bloodapi-catalog-peer-XXXXXXXX)
install -m 755 "$work/listener" "$peer_binary"
[ "$(sudo -n -u nobody id -u)" != "$uid" ]
for socket in "$socket_a" "$socket_b"; do
    [ "$("$peer_binary" check-unix-permission "$socket" 2>&1)" = UNIX_CONNECTED ]
    [ "$(timeout 3 sudo -n -u nobody "$peer_binary" check-unix-permission "$socket" 2>&1)" = UNIX_PERMISSION_DENIED ]
done
start_gateway a "$socket_a"
start_gateway b "$socket_b"
base_a=http://127.0.0.1:$port_a base_b=http://127.0.0.1:$port_b
. "$here/qualification/wire.sh"
catalog_wire_qualification
. "$here/qualification/faults.sh"
catalog_fault_qualification
