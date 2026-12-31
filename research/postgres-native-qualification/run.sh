#!/bin/bash
set -euo pipefail
umask 077
: "${BLOOD_LINUX_ARCHIVE:?Set BLOOD_LINUX_ARCHIVE to the official Blood 0.0.25 linux-arm64 archive}"
image='docker.io/library/postgres@sha256:00bac32e99d4924150fa2a55aa5ae7ef0cea493b04f9484af55219ca20152a57'
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodpg.XXXXXXXX")
name="bloodpg-$(basename "$tmp" | tr '[:upper:]' '[:lower:]')"
cid=
builder=
data_volume=
cleanup() {
    rc=$?
    trap - EXIT
    trap '' HUP INT TERM
    [ -z "$cid" ] || timeout 30 podman rm -fv "$cid" >/dev/null || rc=1
    [ -z "$builder" ] || timeout 30 podman rm -fv "$builder" >/dev/null || rc=1
    if [ -n "$data_volume" ]; then
        status=0
        timeout 30 podman volume exists "$data_volume" || status=$?
        if [ "$status" != 1 ]; then
            echo "data volume removal could not be confirmed (status $status)" >&2
            rc=1
        fi
    fi
    rm -rf "$tmp" || rc=1
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
[ "$(shasum -a 256 "$BLOOD_LINUX_ARCHIVE" | cut -d' ' -f1)" = 68a0dd09f4386ee8a39c4120857e015fc94afa1830ca98341bb7a0fb294b2249 ]
[ "$(podman image inspect --format '{{.Architecture}}' "$image")" = arm64 ]
# The disposable builder has network only for installing its build tools and fetching the
# locked public dependency. It never runs PostgreSQL or receives synthetic database data.
builder=$(podman create --pull=never --network bridge --entrypoint /bin/sleep "$image" 600)
podman start "$builder" >/dev/null
timeout 180 podman exec "$builder" sh -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq clang git ca-certificates >/dev/null'
podman exec "$builder" mkdir -p /tmp/blood /tmp/probe
podman cp "$BLOOD_LINUX_ARCHIVE" "$builder:/tmp/blood.tar.gz"
podman exec "$builder" tar xzf /tmp/blood.tar.gz -C /tmp/blood
podman cp "$here/package.blood" "$builder:/tmp/probe/package.blood"
podman cp "$here/package.lock" "$builder:/tmp/probe/package.lock"
podman cp "$here/client.blood" "$builder:/tmp/probe/main.blood"
timeout 120 podman exec "$builder" sh -c 'cd /tmp/probe && cp package.lock package.lock.original && /tmp/blood/blood --version && /tmp/blood/blood pkg fetch && cmp package.lock.original package.lock && /tmp/blood/blood build --frozen -o /tmp/probe/client && cmp package.lock.original package.lock'
podman cp "$builder:/tmp/probe/client" "$tmp/client"
podman rm -fv "$builder" >/dev/null
builder=
# No host ports or attached networks. The native client runs in this exact namespace.
cid=$(podman create --pull=never --network none --name "$name" -e POSTGRES_HOST_AUTH_METHOD=trust "$image" -c ssl=off -c listen_addresses=127.0.0.1)
data_volume=$(podman inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Name}}{{end}}{{end}}' "$cid")
[ -n "$data_volume" ]
podman start "$cid" >/dev/null
if ! timeout 30 bash -o pipefail -c '
    cid=$1
    while :; do
        if timeout 2 podman logs "$cid" 2>&1 | grep -q "PostgreSQL init process complete; ready for start up." && timeout 2 podman exec "$cid" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; then exit 0; fi
        sleep .1
    done
' _ "$cid"; then
    echo 'server not ready within 30 seconds' >&2
    exit 1
fi
sql() { timeout 15 podman exec -i "$cid" psql -X -qAt -v ON_ERROR_STOP=1 -U postgres postgres "$@"; }
[ "$(sql -c 'SHOW server_version_num')" = 170012 ]
[ "$(sql -c 'SHOW ssl')" = off ]
[ "$(sql -c 'SHOW listen_addresses')" = 127.0.0.1 ]
sql <<'SQL'
CREATE TABLE queue_generation (tenant text NOT NULL, queue text NOT NULL, generation integer NOT NULL, PRIMARY KEY (tenant,queue));
CREATE TABLE queue_payload (tenant text NOT NULL, queue text NOT NULL, payload text NOT NULL, PRIMARY KEY (tenant,queue));
CREATE TABLE cache (tenant text NOT NULL, queue text NOT NULL, generation integer NOT NULL, payload text NOT NULL, PRIMARY KEY (tenant,queue,generation));
INSERT INTO queue_generation VALUES ('tenant-a','queue',1);
INSERT INTO queue_payload VALUES ('tenant-a','queue','v1');
SQL
podman cp "$tmp/client" "$cid:/tmp/client"
printf 'PostgreSQL: %s; image: %s; architecture: %s\n' "$(sql -c 'SHOW server_version')" "$image" "$(podman image inspect --format '{{.Architecture}}' "$image")"
printf 'Network: none; client shares container loopback; ssl off, trust authentication, synthetic data only\n'
timeout 30 podman exec "$cid" /tmp/client
