#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
case "$(uname -m)" in
  arm64|aarch64) digest=bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9 ;;
  x86_64|amd64) digest=cb2ab72283c78af8fa85467c0c60450763eb20d41d4be807c72af77d3eb34999 ;;
  *) echo 'unsupported architecture' >&2; exit 1 ;;
esac
name="b06b-replay-$(date +%s)-$$"
engine=${CONTAINER_ENGINE:-podman}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/b06b-replay.XXXXXXXX")
cleanup() {
  "$engine" rm -fv "$name" >/dev/null 2>&1 || true
  rm -rf "$scratch"
}
trap cleanup EXIT
"$engine" run -d --name "$name" --network none "docker.io/library/redis@sha256:$digest" redis-server --save '' --appendonly no >/dev/null
r() { "$engine" exec "$name" redis-cli --raw "$@"; }
ready=''
for _ in {1..8}; do
  if [[ "$(r PING 2>/dev/null)" == PONG ]]; then ready=yes; break; fi
  sleep 1
done
[[ $ready == yes ]] || { echo 'Redis did not become ready' >&2; exit 1; }
script=$(<transition.lua)
key='synthetic:tenant-a'
now=$(r TIME | head -1)
week=$(( (now + 259200) / 604800 * 604800 - 259200 ))
lo=$((now-30)); hi=$((now+30))
if ((lo < week)); then lo=$week; fi
if ((hi >= week+604800)); then hi=$((week+604799)); fi
# A real publisher provisions this fixture; debit never initializes records.
record='{"tenant":"a","revision":1,"policy":{"tenant_limit":4,"free":2,"pro":10,"principals":{"1:i1:p":{"tier":"free"},"1:i1:q":{"tier":"pro","override":1}}},"meters":{}}'
r SET "$key" "$record" >/dev/null
call() { r EVAL "$script" 1 "$key" "$@"; }
decide() { call "$1" a "$2" "$week" "$lo" "$hi" i "$3" "$4" "${5:-$3}"; }
expect() { local got=$1 expected=$2; if [[ "$got" != "$expected" ]]; then printf 'expected %s, got %s\n' "$expected" "$got" >&2; exit 1; fi; }
redis_second() { local stamp; stamp=$(r TIME); printf '%s\n' "${stamp%%$'\n'*}"; }
expect_denied() {
  local first last reply delay
  first=$(redis_second)
  reply=$(decide debit "$@")
  last=$(redis_second)
  if [[ $reply =~ ^denied[|]([1-9][0-9]{0,5})$ ]]; then
    delay=${BASH_REMATCH[1]}
    if ((delay >= week + 604800 - last && delay <= week + 604800 - first)); then return; fi
  fi
  printf 'expected exhaustion with a primary-clock retry delay, got %s\n' "$reply" >&2
  exit 1
}
state() { r GET "$key"; }
writes() { r INFO commandstats | awk -F'[,=]' '$1 == "cmdstat_set:calls" {print $2}'; }
count=$(writes)
expect "$(decide debit 1 p import)" 'accepted'
expect "$(writes)" "$((count+1))"
expect "$(decide usage 1 p import)" "2|1|1|$((week+604800))"
expect "$(decide debit 1 p import)" 'accepted'
before=$(state)
count=$(writes)
expect_denied 1 p import
expect "$(state)" "$before"
expect "$(writes)" "$count"
expect "$(decide debit 1 q import)" 'accepted'
before=$(state)
expect_denied 1 q import
expect "$(state)" "$before"
expect "$(decide usage 1 p import q)" 'unavailable'
policy='{"tenant_limit":4,"free":3,"pro":10,"principals":{"1:i1:p":{"tier":"pro"},"1:i1:q":{"tier":"pro","override":1}}}'
count=$(writes)
expect "$(call update a 1 "$week" "$lo" "$hi" "$policy")" 'updated'
expect "$(writes)" "$((count+1))"
before=$(state)
count=$(writes)
expect "$(decide debit 1 p import)" 'stale'
expect "$(state)" "$before"
expect "$(writes)" "$count"
expect "$(decide usage 2 p import)" "10|2|8|$((week+604800))"
expect "$(decide debit 2 p other)" 'accepted'
before=$(state)
expect_denied 2 p import
expect "$(state)" "$before"
expect "$(call debit a 2 "$((week-604800))" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(call debit a 2 "$((week+604800))" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(call debit a 2 "$week" "$((now-604800))" "$hi" i p import p)" 'unavailable'
expect "$(call debit wrong 2 "$week" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(decide debit 2 unknown import)" 'unavailable'
expect "$(state)" "$before"
# Another tenant and issuer have independent usage despite identical principal text.
r SET synthetic:tenant-b '{"tenant":"b","revision":1,"policy":{"tenant_limit":1,"free":1,"pro":10,"principals":{"1:j1:p":{"tier":"free"}}},"meters":{}}' >/dev/null
expect "$(r EVAL "$script" 1 synthetic:tenant-b debit b 1 "$week" "$lo" "$hi" j p import p)" 'accepted'
expect "$(r EVAL "$script" 1 synthetic:tenant-b usage b 1 "$week" "$lo" "$hi" j p import p)" "1|1|0|$((week+604800))"
expect "$(r EVAL "$script" 1 synthetic:tenant-b debit b 1 "$week" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(state)" "$before"
# Inspect the actual serialized record independently of the transition's replies.
expect "$(state | jq -r --arg w "$week" '.revision as $r | .meters as $m | "\($r)|\($m["t" + ($w|length|tostring) + ":" + $w])|\($m["p" + ($w|length|tostring) + ":" + $w + "1:i1:p6:import"])|\($m["p" + ($w|length|tostring) + ":" + $w + "1:i1:q6:import"])|\($m["p" + ($w|length|tostring) + ":" + $w + "1:i1:p5:other"])"')" '2|4|2|1|1'
expect "$(call update a 2 "$week" "$lo" "$hi" '{"tenant_limit":-1,"free":2,"pro":10,"principals":{}}')" 'unavailable'
expect "$(call update a 2 "$week" "$lo" "$hi" '{"tenant_limit":0,"tenant_limi\u0074":4,"free":2,"pro":10,"principals":{}}')" 'unavailable'
count=$(writes)
for invalid in 04 4. 4.00000000000000001; do
  expect "$(call update a 2 "$week" "$lo" "$hi" "{\"tenant_limit\":$invalid,\"free\":2,\"pro\":10,\"principals\":{}}")" 'unavailable'
done
expect "$(call update a 2 "$week" "$lo" "$hi" '{"tenant_limit":4,"free":2,"pro":10,"principals":[]}')" 'unavailable'
expect "$(writes)" "$count"
expect "$(state)" "$before"
expect "$(r PTTL "$key")" '-1'
expect "$(r EVAL "$script" 1 synthetic:missing debit a 2 "$week" "$lo" "$hi" i p import p)" 'unavailable'
r SET synthetic:bad '{bad' >/dev/null
expect "$(r EVAL "$script" 1 synthetic:bad debit a 2 "$week" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(r GET synthetic:bad)" '{bad'
r SET synthetic:bad '{"tenant":"a","revision":1,"policy":{"tenant_limit":4,"free":2,"pro":10,"principals":{"1:i1:p":{"tier":"free"}}},"meters":{"broken":2}}' >/dev/null
bad=$(r GET synthetic:bad)
expect "$(r EVAL "$script" 1 synthetic:bad debit a 1 "$week" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(r GET synthetic:bad)" "$bad"
key=synthetic:bad
preset=$(jq -c .policy <<<"$record")
bad="{\"tenant\":\"a\",\"revision\":1,\"policy\":$preset,\"meters\":{\"p${#week}:${week}1:i1:p6:import\":1}}"
r SET "$key" "$bad" >/dev/null
expect "$(decide debit 1 q import)" 'unavailable'
expect "$(state)" "$bad"
bad="{\"revision\":9,${record:1}"
r SET "$key" "$bad" >/dev/null
expect "$(decide debit 1 q import)" 'unavailable'
expect "$(state)" "$bad"
empty_meters='"meters":{}'
array_meters='"meters":[]'
for bad in "${record/\"revision\":1/\"revision\":01}" "${record/"$empty_meters"/"$array_meters"}"; do
  r SET "$key" "$bad" >/dev/null
  expect "$(decide debit 1 q import)" 'unavailable'
  expect "$(state)" "$bad"
done
r SET synthetic:expiring "$record" EX 300 >/dev/null
expect "$(r EVAL "$script" 1 synthetic:expiring debit a 1 "$week" "$lo" "$hi" i p import p)" 'unavailable'
expect "$(r GET synthetic:expiring)" "$record"
printf 'PASS: tenant-a used=4, tenant-b used=1; exact SET counts and invalid policy, record, TTL, time or scope refused\n'
key=synthetic:issuers
r SET "$key" '{"tenant":"a","revision":1,"policy":{"tenant_limit":4,"free":1,"pro":10,"principals":{"1:i1:p":{"tier":"free"},"1:j1:p":{"tier":"free"}}},"meters":{}}' >/dev/null
expect "$(decide debit 1 p import)" 'accepted'
expect "$(call debit a 1 "$week" "$lo" "$hi" j p import p)" 'accepted'
expect "$(state | jq -r --arg key "${#week}:$week" '.meters | "\(.["t" + $key])|\(.["p" + $key + "1:i1:p6:import"])|\(.["p" + $key + "1:j1:p6:import"])"')" '2|1|1'
printf 'PASS: same tenant and principal text consumed separate issuer meters\n'
key=synthetic:contended
r SET "$key" "$record" >/dev/null
pids=()
first=$(redis_second)
for index in {0..7}; do
  decide debit 1 p import >"$scratch/$index" &
  pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
last=$(redis_second)
expect "$(awk -F '|' -v min="$((week+604800-last))" -v max="$((week+604800-first))" '
  $0=="accepted" { a++ }
  NF==2 && $1=="denied" && $2 ~ /^[1-9][0-9]*$/ && $2>=min && $2<=max { d++ }
  END { printf "%d|%d", a, d }
' "$scratch"/[0-7])" '2|6'
expect "$(state | jq -c '.meters | [.[]] | sort')" '[2,2]'
printf 'PASS: eight simultaneous Redis clients admitted two; six refusals returned primary-clock retry delays\n'

key=synthetic:retention
closed=$((week - 1209600))
full=$(jq -c --arg week "$week" --arg closed "$closed" '
  def part($name): "\($name|length):\($name)";
  .meters = (reduce range(1021) as $i
    ({("t" + part($closed)):1021, ("t" + part($week)):2, ("p" + part($week) + "1:i1:p6:import"):2};
     .["p" + part($closed) + "1:i1:p" + part("archive-\($i)")] = 1))
' <<<"$record")
expect "$(jq '.meters | length' <<<"$full")" '1024'
r SET "$key" "$full" >/dev/null
before=$(state)
count=$(writes)
expect "$(decide usage 1 p import)" "2|2|0|$((week+604800))"
expect_denied 1 p import
expect "$(decide debit 2 q import)" stale
expect "$(state)" "$before"
expect "$(writes)" "$count"
r CONFIG SET maxmemory 1 >/dev/null
failure=$(decide debit 1 q import)
case "$failure" in OOM*) ;; *) printf 'expected an OOM refusal, got %s\n' "$failure" >&2; exit 1 ;; esac
expect "$(state)" "$before"
r CONFIG SET maxmemory 0 >/dev/null
expect "$(decide debit 1 q import)" accepted
expect "$(writes)" "$((count+1))"
expect "$(state | jq -c '.meters | [.[]] | sort')" '[1,2,3]'
expect "$(decide usage 1 p import)" "2|2|0|$((week+604800))"
expect "$(r PTTL "$key")" '-1'
expect "$(state | jq -cS '{tenant,revision,policy}')" "$(jq -cS '{tenant,revision,policy}' <<<"$record")"
printf 'PASS: accepted debit retired 1022 closed meters at capacity without resetting active use; refused attempts left the record unchanged\n'

bad=$(jq -c --arg id "t${#closed}:$closed" '.meters[$id] -= 1' <<<"$full")
r SET "$key" "$bad" >/dev/null
expect "$(decide debit 1 q import)" unavailable
expect "$(state)" "$bad"
printf 'PASS: retiring a week cannot hide inconsistent counters\n'

r SET "$key" "$(jq -c --arg w "$closed" '
  .meters = {("t" + ($w|length|tostring) + ":" + $w):1,
             ("p" + ($w|length|tostring) + ":" + $w + "1:i1:p6:import"):1}
' <<<"$record")" >/dev/null
expect "$(call update a 1 "$week" "$lo" "$hi" "$policy")" updated
expect "$(state | jq -c '.meters | [.[]] | sort')" '[1,1]'
expect "$(decide usage 2 p import)" "10|0|10|$((week+604800))"
expect "$(r PTTL "$key")" '-1'
printf 'PASS: policy-only updates retain the prior meter history\n'

key=synthetic:retention-boundary
monday=1799020800 # 2027-01-04 00:00:00 UTC
prior=$((monday - 604800))
cutoff=$((monday + 3600))
edge_record=$(jq -c --arg prior "$prior" --arg monday "$monday" '
  def part($w): "\($w|length):\($w)";
  .meters = {("t" + part($prior)):1, ("p" + part($prior) + "1:i1:p6:import"):1,
             ("t" + part($monday)):1, ("p" + part($monday) + "1:i1:p6:import"):1}
' <<<"$record")
# Inject only the subject's clock to exercise the same cutoff on any weekday.
# Reads, validation, and the final replacement still run on the pinned Redis server.
fixed_script=$(printf '
local invoke = redis.call
local redis = {call = function(command, ...)
  if command == "TIME" then return {"%s", "0"} end
  return invoke(command, ...)
end}
%s\n' "$cutoff" "$script")
for lower in "$((cutoff-1))" "$cutoff"; do
  r SET "$key" "$edge_record" >/dev/null
  expect "$(r EVAL "$fixed_script" 1 "$key" debit a 1 "$monday" "$lower" "$cutoff" i p import p)" accepted
  expected='[2,2]'
  if ((lower < cutoff)); then expected='[1,1,2,2]'; fi
  expect "$(state | jq -c '.meters | [.[]] | sort')" "$expected"
done
printf 'PASS: Monday 01:00 lower bound retires both old meters; a straddling interval retains them\n'
