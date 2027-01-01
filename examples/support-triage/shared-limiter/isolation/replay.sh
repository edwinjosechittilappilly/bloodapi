#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

engine=${CONTAINER_ENGINE:-podman}
case "$engine" in podman|docker) ;; *) echo 'Use Podman or Docker' >&2; exit 2 ;; esac
case $(uname -m) in
  arm64|aarch64) digest=bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9 ;;
  x86_64|amd64) digest=cb2ab72283c78af8fa85467c0c60450763eb20d41d4be807c72af77d3eb34999 ;;
  *) echo 'Unsupported architecture' >&2; exit 2 ;;
esac
image="docker.io/library/redis@sha256:$digest"
quota="b06b-quota-$(date +%s)-$$"
cache="b06b-cache-$(date +%s)-$$"
socket=/tmp/bloodapi-redis.sock
started=()
cleanup() {
  local status=$?
  if ((${#started[@]})) && ! "$engine" rm -f "${started[@]}" >/dev/null; then status=1; fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

raw() { "$engine" exec "$1" redis-cli -e --raw -s "$socket" "${@:2}"; }
auth() {
  local name=$1 account=$2 password=$3
  shift 3
  "$engine" exec -e "REDISCLI_AUTH=$password" "$name" redis-cli -e --raw -s "$socket" --user "$account" "$@"
}
expect() {
  if [[ $1 != "$2" ]]; then printf 'Expected %s, got %s\n' "$2" "$1" >&2; exit 1; fi
}
refuse() {
  local kind=$1 reply
  shift
  if reply=$("$@" 2>&1) || [[ $reply != *"$kind"* ]]; then
    printf 'Expected Redis refusal %s, got %s\n' "$kind" "$reply" >&2
    exit 1
  fi
}
for name in "$quota" "$cache"; do
  "$engine" run --detach --network none --name "$name" "$image" redis-server \
    --port 0 --unixsocket "$socket" --unixsocketperm 700 --save '' --appendonly no >/dev/null
  started+=("$name")
  for _ in {1..12}; do raw "$name" PING 2>/dev/null && break; sleep 0.2; done
  expect "$(raw "$name" PING)" PONG
  expect "$("$engine" inspect --format '{{.HostConfig.NetworkMode}}' "$name")" none
done

# These credentials are generated per run and exist only on the two disposable stores.
quota_admin=$(raw "$quota" ACL GENPASS)
cache_admin=$(raw "$cache" ACL GENPASS)
authority_secret=$(raw "$quota" ACL GENPASS)
cache_secret=$(raw "$cache" ACL GENPASS)
expect "$(raw "$quota" ACL SETUSER operator on ">$quota_admin" allkeys allchannels +@all)" OK
expect "$(raw "$cache" ACL SETUSER operator on ">$cache_admin" allkeys allchannels +@all)" OK
expect "$(raw "$quota" ACL SETUSER authority on ">$authority_secret" '~quota:*' +eval +time +get +pttl +set)" OK
expect "$(raw "$cache" ACL SETUSER app on ">$cache_secret" '~result:*' +get +set)" OK
qadmin() { auth "$quota" operator "$quota_admin" "$@"; }
cadmin() { auth "$cache" operator "$cache_admin" "$@"; }
authority() { auth "$quota" authority "$authority_secret" "$@"; }
result_cache() { auth "$cache" app "$cache_secret" "$@"; }
expect "$(qadmin ACL SETUSER default off)" OK
expect "$(cadmin ACL SETUSER default off)" OK
refuse NOAUTH raw "$quota" GET quota:a
refuse NOAUTH raw "$cache" GET result:current
refuse WRONGPASS auth "$quota" operator "$cache_admin" GET quota:a
refuse WRONGPASS auth "$cache" operator "$quota_admin" GET result:current
refuse WRONGPASS auth "$quota" app "$cache_secret" GET quota:a
refuse WRONGPASS auth "$cache" authority "$authority_secret" GET result:current
refuse NOPERM authority FLUSHALL
refuse NOPERM authority SET result:current bad
refuse NOPERM result_cache FLUSHALL
refuse NOPERM result_cache SET quota:a bad
printf 'PASS: anonymous, cross-store and wrong-scope operations refused\n'

# The subject clock is sufficient for this isolation witness, not for a quota admission authority.
now=$(qadmin TIME)
now=${now%%$'\n'*}
week=$(( (now + 259200) / 604800 * 604800 - 259200 ))
low=$((now - 30)); high=$((now + 30))
if ((low < week)); then low=$week; fi
if ((high >= week + 604800)); then high=$((week + 604799)); fi
script=$(<../authority/transition.lua)
quota_key=quota:a
expect "$(qadmin SET "$quota_key" '{"tenant":"a","revision":1,"policy":{"tenant_limit":1,"free":1,"pro":10,"principals":{"1:i1:p":{"tier":"free"}}},"meters":{}}')" OK
decide() { authority EVAL "$script" 1 "$quota_key" "$1" a 1 "$week" "$low" "$high" i p import p; }
expect_denied() {
  local reply
  reply=$(decide debit)
  if [[ ! $reply =~ ^denied[|][1-9][0-9]{0,5}$ ]]; then
    printf 'Expected a quota refusal with retry delay, got %s\n' "$reply" >&2
    exit 1
  fi
}
expect "$(decide debit)" accepted
before=$(qadmin GET "$quota_key")

expect "$(result_cache SET result:current cached)" OK
expect "$(cadmin FLUSHALL SYNC)" OK
expect "$(result_cache GET result:current)" ''
expect_denied
expect "$(qadmin GET "$quota_key")" "$before"

memory=$(cadmin INFO memory | awk -F '[:\r]' '$1 == "used_memory" { print $2 }')
expect "$(cadmin CONFIG SET maxmemory-policy allkeys-lru maxmemory "$((memory + 262144))")" OK
printf -v payload '%32768s' ''
for index in {1..24}; do expect "$(result_cache SET "result:$index" "$payload")" OK; done
evicted=$(cadmin INFO stats | awk -F '[:\r]' '$1 == "evicted_keys" { print $2 }')
((evicted > 0))
expect_denied
expect "$(decide usage)" "1|1|0|$((week + 604800))"
expect "$(qadmin GET "$quota_key")" "$before"
printf 'PASS: cache flush and %s Redis evictions left quota exhausted and record unchanged\n' "$evicted"

"$engine" stop "$quota" >/dev/null
if decide usage >/dev/null 2>&1; then printf 'Stopped quota store answered\n' >&2; exit 1; fi
expect "$(result_cache SET result:after-outage available)" OK
expect "$(result_cache GET result:after-outage)" available
printf 'PASS: cache still serves reads and writes while quota store is stopped\n'
