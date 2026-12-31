#!/bin/sh
set -eu

# Isolated qualification only: never point this at an existing Redis instance.
: "${BLOOD:?Set BLOOD to the absolute path of the reviewed Blood compiler}"
engine=${CONTAINER_ENGINE:-podman}
image=docker.io/library/redis@sha256:bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-redis-proof.XXXXXXXX")
quota="bloodapi-quota-$(basename "$tmp")"
cache="bloodapi-cache-$(basename "$tmp")"
label="bloodapi.redis-proof=$(basename "$tmp")"
owned=0
a=
b=
cleanup() {
    status=$?
    trap - 0 HUP INT TERM
    for pid in "$a" "$b"; do
        if [ -n "$pid" ]; then
            kill "$pid" 2>/dev/null || :
            wait "$pid" 2>/dev/null || :
        fi
    done
    if [ "$owned" -eq 1 ]; then
        if ids=$("$engine" ps -aq --filter "label=$label"); then
            for id in $ids; do
                if ! "$engine" rm -f -v "$id" >/dev/null; then
                    printf 'Failed to remove Redis fixture: %s\n' "$id" >&2
                    [ "$status" -ne 0 ] || status=1
                fi
            done
        else
            printf 'Failed to find Redis fixtures for cleanup\n' >&2
            [ "$status" -ne 0 ] || status=1
        fi
    fi
    if ! rm -rf "$tmp"; then
        printf 'Failed to remove temporary directory: %s\n' "$tmp" >&2
        [ "$status" -ne 0 ] || status=1
    fi
    exit "$status"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' "$here/package.blood")
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
existing=$("$engine" ps -aq --filter "label=$label")
if [ -n "$existing" ]; then
    printf 'Redis fixture label is already in use: %s\n' "$label" >&2
    exit 1
fi
owned=1
"$engine" run -d --pull=never --label "$label" --name "$quota" -p 127.0.0.1::6379 "$image" redis-server --save '' --appendonly no --maxmemory-policy noeviction >/dev/null
"$engine" run -d --pull=never --label "$label" --name "$cache" -p 127.0.0.1::6379 "$image" redis-server --save '' --appendonly no >/dev/null
port=$("$engine" port "$quota" 6379 | sed -n 's/^127\.0\.0\.1://p')
[ -n "$port" ]
cli() { "$engine" exec "$quota" redis-cli --raw "$@"; }
eval_debit() { "$engine" exec -i "$quota" redis-cli --raw --eval /dev/stdin "$1" "$2" , "$3" "$4" "$expiry" < "$here/debit.lua"; }
expect() { if [ "$1" != "$2" ]; then printf 'expected %s, got %s\n' "$2" "$1" >&2; exit 1; fi; }
wait_ready() {
    attempt=0
    until [ "$("$engine" exec "$1" redis-cli --raw PING 2>/dev/null || :)" = PONG ]; do
        attempt=$((attempt + 1))
        [ "$attempt" -lt 10 ] || { printf 'Redis fixture did not become ready: %s\n' "$1" >&2; return 1; }
        sleep 1
    done
}
wait_ready "$quota"
wait_ready "$cache"
expect "$(cli CONFIG GET maxmemory-policy | tail -n 1)" noeviction
now=$(date -u +%s)
week=$(( ((now + 259200) / 604800) * 604800 - 259200 ))
reset=$((week + 604800))
expiry=$((reset + 3600))
script=$(cat "$here/debit.lua")
cp "$here/package.blood" "$here/package.lock" "$tmp/"
sed -e "s|@PORT@|$port|g" -e "s|@WEEK@|$week|g" -e "s|@EXPIRY@|$expiry|g" -e "s|@SCRIPT@|$script|g" "$here/client.blood.in" > "$tmp/main.blood"
(cd "$tmp" && "$BLOOD" build --frozen -o "$tmp/client")
"$tmp/client" > "$tmp/a" & a=$!
"$tmp/client" > "$tmp/b" & b=$!
attempt=0
until [ "$(cli GET proof:ready)" = 2 ]; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 100 ]; then
        printf 'Clients did not reach the admission rendezvous\n' >&2
        exit 1
    fi
    sleep 0.1
done
expect "$(cli SET proof:release 1)" OK
wait "$a"
a=
wait "$b"
b=
for f in a b; do
    [ "$(wc -l < "$tmp/$f" | tr -d ' ')" = 200 ]
    [ "$(grep -c '^invalid$' "$tmp/$f" || :)" = 0 ]
    [ "$(grep -c '^admit$' "$tmp/$f" || :)" -gt 0 ]
done
admitted_a=$(grep -c '^admit$' "$tmp/a" || :)
admitted_b=$(grep -c '^admit$' "$tmp/b" || :)
expect "$((admitted_a + admitted_b))" 100
ta="quota:tenant-a:$week"; alice="quota:tenant-a:alice:$week"
expect "$(cli GET "$ta")" 100
expect "$(cli GET "$alice")" 100
expect "$(cli EXPIRETIME "$ta")" "$expiry"
expect "$(cli EXPIRETIME "$alice")" "$expiry"
# A denied second meter must not debit the first.
tb="quota:tenant-b:$week"; bob="quota:tenant-b:bob:$week"; carol="quota:tenant-b:carol:$week"
expect "$(eval_debit "$tb" "$bob" 100 2)" 1
expect "$(eval_debit "$tb" "$bob" 100 2)" 1
expect "$(eval_debit "$tb" "$bob" 100 2)" 0
expect "$(cli GET "$tb")" 2
# A separate principal has a separate counter under the same tenant.
expect "$(eval_debit "$tb" "$carol" 100 2)" 1
expect "$(cli GET "$carol")" 1
# Tier/ceiling changes preserve Bob's existing meter.
expect "$(eval_debit "$tb" "$bob" 100 4)" 1
expect "$(eval_debit "$tb" "$bob" 100 1)" 0
expect "$(cli GET "$bob")" 3
expect "$(cli GET "$tb")" 4
"$engine" exec "$cache" redis-cli SET cached value >/dev/null
expect "$("$engine" exec "$cache" redis-cli --raw FLUSHDB)" OK
expect "$(cli GET "$bob")" 3
expect "$(eval_debit "$tb" "$bob" 100 3)" 0
expect "$(cli GET "$tb")" 4
printf 'Redis %s; two Blood clients admitted %s + %s = 100; isolated principals, tier changes, TTL and cache flush passed\n' "$(cli INFO server | tr -d '\r' | sed -n 's/^redis_version://p')" "$admitted_a" "$admitted_b"
# Two new real client connections must fail after the isolated quota server stops.
"$engine" stop "$quota" >/dev/null
for f in outage-a outage-b; do
    status=0
    "$tmp/client" > "$tmp/$f" 2>&1 || status=$?
    expect "$status" 3
    expect "$(cat "$tmp/$f")" connect-error
done
printf 'Both Blood clients failed to connect during stopped-server outage; no admission output.\n'
