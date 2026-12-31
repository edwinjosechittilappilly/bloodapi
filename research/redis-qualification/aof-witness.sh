#!/bin/sh
set -eu

# Synthetic, single-host experiment. The local checksum is a test oracle, not a
# durable continuity control or a production recovery procedure.
engine=${CONTAINER_ENGINE:-podman}
image=docker.io/library/redis@sha256:bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9
root=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-aof-witness.XXXXXXXX")
name="bloodapi-aof-$(basename "$root")"
label="bloodapi.aof-witness=$(basename "$root")"
created=0
cleanup() {
    status=$?
    trap '' HUP INT TERM
    trap - 0
    if [ "$created" = 1 ]; then
        ids=$("$engine" ps -aq --filter "label=$label") || { echo 'Cannot locate fixture container' >&2; exit 1; }
        if [ -n "$ids" ]; then
            # IDs come exclusively from the unique fixture label.
            "$engine" rm -f -v $ids >/dev/null || { echo 'Cannot remove fixture container' >&2; exit 1; }
        fi
    fi
    rm -rf "$root" || exit 1
    exit "$status"
}
trap cleanup 0
trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM
fail() { echo "$*" >&2; exit 1; }
expect() { [ "$1" = "$2" ] || fail "Expected [$2], got [$1]"; }
cli() { "$engine" exec "$name" redis-cli --raw "$@"; }
ready() {
    n=0
    until [ "$(cli PING 2>/dev/null || :)" = PONG ]; do
        n=$((n + 1)); [ "$n" -lt 50 ] || fail 'Redis did not become ready'
        sleep 0.1
    done
}
start() {
    [ -z "$("$engine" ps -aq --filter "label=$label")" ] || fail 'Fixture label already in use'
    created=1
    # /data is an engine-managed anonymous volume, never a host bind mount.
    # This avoids container UID ownership changes in the caller's scratch tree.
    "$engine" run -d --pull=never --label "$label" --name "$name" --network none \
        "$image" redis-server --save '' --appendonly yes \
        --appendfsync always --aof-load-truncated no --maxmemory 64mb \
        --maxmemory-policy noeviction >/dev/null
    ready
}
remove_container() {
    data_volume=$("$engine" inspect --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' "$name")
    [ -n "$data_volume" ] || fail 'Fixture data volume not found'
    "$engine" rm -f -v "$name" >/dev/null
    if "$engine" volume inspect "$data_volume" >/dev/null 2>&1; then
        fail 'Fixture data volume was not removed'
    fi
}
config_ok() {
    [ "$(cli CONFIG GET appendonly | tail -n 1)" = yes ] &&
    [ "$(cli CONFIG GET appendfsync | tail -n 1)" = always ] &&
    [ "$(cli CONFIG GET aof-load-truncated | tail -n 1)" = no ] &&
    [ "$(cli CONFIG GET maxmemory-policy | tail -n 1)" = noeviction ] &&
    [ "$(cli CONFIG GET maxmemory | tail -n 1)" = 67108864 ]
}
# A trusted test oracle records exact file names and bytes outside Redis. Refuse
# before starting Redis on any missing, extra, changed, or truncated AOF file.
manifest() (
    cd "$root/data" || exit 1
    find appendonlydir -type f -print > "$root/files-unsorted" || exit 1
    LC_ALL=C sort "$root/files-unsorted" > "$root/files" || exit 1
    while IFS= read -r f; do
        shasum -a 256 "$f" || exit 1
    done < "$root/files"
)
preflight() {
    [ -d "$root/data/appendonlydir" ] || return 1
    manifest > "$root/current" || return 1
    cmp -s "$root/expected" "$root/current"
}
record_matches() {
    [ "$(cli EVAL 'if redis.call("GET",KEYS[1]) == ARGV[1] then return 1 else return 0 end' 1 "$key" "$record")" = 1 ]
}
require_record() {
    config_ok && record_matches && [ "$(cli TTL "$key")" = -1 ]
}
mkdir "$root/data"
key=synthetic:authority
record='v1|tenant=synthetic|revision=7|week=2026-12-28|used=1'
start
expect "$(cli INFO server | tr -d '\r' | sed -n 's/^redis_version://p')" 8.4.10
config_ok || fail 'Initial configuration mismatch'
expect "$(cli SET "$key" "$record")" OK
expect "$(cli TTL "$key")" -1
# This is SIGKILL of the Redis container process, not a power-loss test.
"$engine" kill --signal KILL "$name" >/dev/null
# A stopped endpoint must not count as an admission or initialize a record.
if cli PING >/dev/null 2>&1; then fail 'Stopped Redis unexpectedly available'; fi
"$engine" cp "$name:/data/appendonlydir" "$root/data/"
manifest > "$root/expected"
[ -s "$root/expected" ] || fail 'No AOF files recorded'
cp -R "$root/data/appendonlydir" "$root/intact"
preflight || fail 'Intact AOF rejected'
# Inject command failures to prove the scan cannot silently accept partial output.
if (find() { return 1; }; preflight); then fail 'Failed file scan accepted'; fi
if (sort() { return 1; }; preflight); then fail 'Failed file sort accepted'; fi
if (
    shasum() {
        if [ -e "$root/hash-seen" ]; then : > "$root/hash-failed"; return 1; fi
        : > "$root/hash-seen"
        command shasum "$@"
    }
    preflight
); then fail 'Partial hash scan accepted'; fi
[ -e "$root/hash-failed" ] || fail 'Partial hash failure injection did not run'
"$engine" start "$name" >/dev/null
ready
require_record || fail 'Acknowledged record not retained with required config'
# A definite revision mismatch does not mutate the serialized record.
result=$(cli EVAL 'local v=redis.call("GET",KEYS[1]); if v ~= ARGV[1] then return "MISMATCH" end; redis.call("SET",KEYS[1],ARGV[2]); return "UPDATED"' 1 "$key" 'wrong revision' 'replacement')
expect "$result" MISMATCH
record_matches || fail 'Mismatch changed record bytes'
# The exact comparison must reject trailing bytes, including a newline.
expect "$(cli EVAL 'return redis.call("APPEND",KEYS[1],string.char(10))' 1 "$key")" "$(( ${#record} + 1 ))"
if record_matches; then fail 'Record with trailing bytes accepted'; fi
expect "$(cli SET "$key" "$record")" OK
record_matches || fail 'Restored record differs'
# Incorrect live configuration is an early refusal, not a reset.
expect "$(cli CONFIG SET appendfsync everysec)" OK
if require_record; then fail 'Wrong configuration accepted'; fi
record_matches || fail 'Wrong configuration changed record'
expect "$(cli CONFIG SET appendfsync always)" OK
# Missing record is refused, never recreated by the gate.
expect "$(cli DEL "$key")" 1
if require_record; then fail 'Missing record accepted'; fi
expect "$(cli EXISTS "$key")" 0
remove_container
# Restore only this experiment's saved files; each corrupted variant must fail
# before the server is started. No external or production state is touched.
rm -rf "$root/data/appendonlydir"; cp -R "$root/intact" "$root/data/appendonlydir"
preflight || fail 'Saved AOF rejected'
aof=$(find "$root/data/appendonlydir" -type f -name '*.aof' | LC_ALL=C sort | tail -n 1)
[ -n "$aof" ] || fail 'No AOF data file'
rm "$aof"
if preflight; then fail 'Missing AOF accepted'; fi
rm -rf "$root/data/appendonlydir"; cp -R "$root/intact" "$root/data/appendonlydir"
aof=$(find "$root/data/appendonlydir" -type f -name '*.aof' | LC_ALL=C sort | tail -n 1)
printf 'wrong' >> "$aof"
if preflight; then fail 'Changed AOF accepted'; fi
rm -rf "$root/data/appendonlydir"; cp -R "$root/intact" "$root/data/appendonlydir"
aof=$(find "$root/data/appendonlydir" -type f -name '*.aof' | LC_ALL=C sort | tail -n 1)
: > "$aof"
if preflight; then fail 'Truncated AOF accepted'; fi
printf 'Redis 8.4.10 ARM64: SIGKILL restart retained acknowledged synthetic record; definite mismatch preserved it; trailing bytes, stopped, config, missing record, missing/changed/truncated AOF and injected scan errors refused. No power-loss or failover claim.\n'
