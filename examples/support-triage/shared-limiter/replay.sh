#!/bin/bash
set +x
set -euo pipefail

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
edge=$here/../auth-edge
blood=${BLOOD:-blood}
engine=${CONTAINER_ENGINE:-docker}
if [[ $(uname -s):$(uname -m) != Linux:x86_64 || $(id -u) == 0 ]]; then
    echo 'Use an unprivileged Ubuntu 24.04 x86-64 host for this synthetic replay' >&2
    exit 2
fi
for tool in "$blood" "$engine" clang curl dpkg-deb jq lsof node openssl timeout; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 2; }
done
umask 077
work=/tmp/bap-quota-$(openssl rand -hex 8)
mkdir "$work" "$work/ipc" "$work/a" "$work/b"
redis= pids=() stage=build
. "$edge/issuer.sh"
# The catalog replay uses the same fixture OAuth clients, not catalog access grants.
. "$here/../application-cache/launch/fixture.sh"
cleanup() {
    local status=$?
    trap - EXIT INT HUP TERM
    if ((status != 0)); then printf 'Shared quota replay failed at %s\n' "$stage" >&2; fi
    for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || :; done
    for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || :; done
    if [[ -n $redis ]]; then timeout 10 "$engine" rm -fv "$redis" >/dev/null || status=1; fi
    issuer_stop || status=1
    rm -rf "$work"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 1' INT HUP TERM

stage=build
mkdir -p "$work/authority" "$work/listener-src"
cp "$here/authority/native/"{main.blood,package.blood,package.lock} "$work/authority/"
(cd "$work/authority" && "$blood" pkg fetch && "$blood" --frozen build shared_quota_authority.main -o "$work/authority-bin")
cmp "$here/authority/native/package.lock" "$work/authority/package.lock"
app=examples/support-triage/shared-limiter/http
mkdir -p "$work/tree/$app"
cp "$here/http/"{main.blood,package.blood} "$work/tree/$app/"
cp "$root/package.blood" "$work/tree/"
cp -R "$root/src" "$work/tree/src"
cp "$here/http/package.lock" "$work/tree/package.lock"
sed "s|members: \[\"\.\"\]|members: [\".\", \"$app\"]|" "$root/workspace.blood" > "$work/tree/workspace.blood"
(cd "$work/tree" && "$blood" pkg fetch && "$blood" --frozen build shared_quota_replica.main -o "$work/replica")
cmp "$here/http/package.lock" "$work/tree/package.lock"
cp "$edge/"{package.blood,package.lock,gateway-fixture.blood} "$work/listener-src/"
(cd "$work/listener-src" && "$blood" pkg fetch && "$blood" --frozen build gateway_fixture.main -o "$work/listener")
sh "$edge/nginx-package.sh" "$work/nginx.deb"
dpkg-deb -x "$work/nginx.deb" "$work/nginx-root"
nginx=$work/nginx-root/usr/sbin/nginx

stage=issuer
export BLOODAPI_PROTECTED_CORE=1 BLOODAPI_PROTECTED_TICKETS=1
issuer_start
make_credential alice "$work/alice.curl"
make_credential bob "$work/bob.curl"

wait_socket() {
    local path=$1
    for _ in {1..40}; do [[ -S $path ]] && return 0; sleep .1; done
    return 1
}
start_replica() {
    local replica=$1 socket=$work/$1/app.sock port pid
    "$work/replica" "$socket" "$issuer_url" "$work/ipc/replay.sock" > "$work/$replica/app.log" 2>&1 &
    pids+=("$!")
    wait_socket "$socket"
    port=$("$work/listener" free-port 2>&1)
    sh "$edge/protected-gateway-nginx.sh" "$socket" "$port" "$decision_url" > "$work/$replica/nginx.conf"
    "$nginx" -p "$work/$replica/" -c "$work/$replica/nginx.conf" -g 'daemon off;' > "$work/$replica/edge.log" 2>&1 &
    pid=$!; pids+=("$pid")
    printf 'http://127.0.0.1:%s\n' "$port" > "$work/$replica/url"
    for _ in {1..40}; do
        if lsof -nP -a -p "$pid" -iTCP@127.0.0.1:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then return 0; fi
        sleep .1
    done
    return 1
}

stage=redis
image=docker.io/library/redis@sha256:cb2ab72283c78af8fa85467c0c60450763eb20d41d4be807c72af77d3eb34999
uid=$(id -u); gid=$(id -g)
redis=$("$engine" run -d --init --network none -v "$work/ipc:$work/ipc" "$image" --port 0 \
    --unixsocket /tmp/store.sock --unixsocketperm 777 --pidfile /tmp/store.pid --save '' --appendonly yes \
    --appendfsync always --aof-load-truncated no --auto-aof-rewrite-percentage 0 --maxmemory 64mb --maxmemory-policy noeviction)
if ! "$engine" exec --user "$uid:$gid" "$redis" test -w "$work/ipc"; then
    echo 'Container UID cannot write the private IPC directory; use Docker without UID remapping' >&2
    exit 2
fi
redis_cli() { timeout 5 "$engine" exec -i "$redis" redis-cli -e --raw -s /tmp/store.sock "$@"; }
for _ in {1..40}; do
    if [[ $(redis_cli PING 2>/dev/null || :) == PONG ]]; then break; fi
    sleep .1
done
[[ $(redis_cli PING) == PONG ]]
seed() {
    local tenant=$1 ceiling=$2 subject=$3 more=${4:-}
    jq -cn --arg tenant "$tenant" --arg issuer "$issuer_url" --arg subject "$subject" --arg more "$more" --argjson cap "$ceiling" '
        def key($s): "\($issuer | length):\($issuer)\($s | length):\($s)";
        {tenant:$tenant,revision:1,policy:{tenant_limit:$cap,free:100,pro:10000,principals:
            (if $more == "" then {(key($subject)):{tier:"pro"}}
             else {(key($subject)):{tier:"free"},(key($more)):{tier:"free"}} end)},meters:{}}' |
        tr -d '\n' | redis_cli -x SET "quota:$tenant" | grep -qx OK
}
seed acme 1 alice bob
seed beta 5 bob
seed gamma 2 bob
"$engine" cp "$work/authority-bin" "$redis:/tmp/authority"
"$engine" exec "$redis" chmod 755 /tmp/authority
"$engine" cp "$here/authority/transition.lua" "$redis:/tmp/transition.lua"
"$engine" exec "$redis" chmod 644 /tmp/transition.lua
"$engine" exec --user "$uid:$gid" "$redis" sh -eu -c '
    umask 077
    r() { redis-cli -e --raw -s /tmp/store.sock "$@"; }
    r ACL GENPASS >/tmp/authority.secret
    r ACL GENPASS >/tmp/inspector.secret
    test "$(r ACL SETUSER authority on ">$(cat /tmp/authority.secret)" "~quota:*" +eval +get +set +pttl +time)" = OK
    test "$(r ACL SETUSER inspector on ">$(cat /tmp/inspector.secret)" "~quota:*" +get +info +time)" = OK
    test "$(r ACL SETUSER default off)" = OK
'
inspect() {
    timeout 5 "$engine" exec --user "$uid:$gid" "$redis" sh -eu -c '
        REDISCLI_AUTH=$(cat /tmp/inspector.secret) exec redis-cli --user inspector -e --raw -s /tmp/store.sock "$@"
    ' _ "$@"
}

stage=application
start_replica a
start_replica b
# Independent synthetic bounds only. Redis's own TIME is checked inside the transition.
now=$(date -u +%s)
week=$(((now + 259200) / 604800 * 604800 - 259200))
low=$((now - 2)); high=$((now + 55)); reset=$((week + 604800))
if ((low < week || high >= reset)); then echo 'Synthetic UTC interval overlaps Monday; refusing to start' >&2; exit 1; fi
start_authority() {
    local socket=$1 revision=$2
    "$engine" exec -d --user "$uid:$gid" "$redis" /tmp/authority "$work/ipc/$socket" /tmp/store.sock \
        /tmp/authority.secret /tmp/transition.lua "$issuer_url" "$week" "$low" "$high" "$revision"
    wait_socket "$work/ipc/$socket"
}
start_authority authority.sock 1
start_authority authority-v2.sock 2
node "$here/http/reply-loss.cjs" "$work/ipc" > "$work/relay.log" 2>&1 &
relay=$!
pids+=("$relay")
wait_socket "$work/ipc/replay.sock"

request() {
    local replica=$1 actor=$2 suffix=$3 label=$4
    shift 4
    local config=()
    if [[ $actor != anonymous ]]; then config=(-K "$work/$actor.curl"); fi
    curl --noproxy '*' --fail-early -sS --max-time 5 "${config[@]}" -o "$work/$label.json" \
        -D "$work/$label.head" -w '%{http_code}\n' "$@" "$(<"$work/$replica/url")/tenants/$suffix" > "$work/$label.status"
}
expect_status() {
    local label=$1 expected=$2
    if [[ $(<"$work/$label.status") != "$expected" ]]; then
        printf '%s: expected %s, got %s\n' "$label" "$expected" "$(<"$work/$label.status")" >&2
        return 1
    fi
}
header() {
    awk -F: -v key="$2" 'tolower($1) == key {
        sub(/^[^:]+:[ \t]*/, ""); sub(/[ \t\r]*$/, ""); print
    }' "$work/$1.head"
}
header_count() { awk -F: -v key="$2" 'tolower($1) == key { n++ } END { print n+0 }' "$work/$1.head"; }
problem() {
    local label=$1 status=$2 kind=$3 id
    expect_status "$label" "$status"
    id=$(header "$label" x-request-id)
    [[ $id =~ ^[0-9a-f]{32}$ ]]
    jq -e --arg id "$id" --argjson status "$status" --arg kind "urn:bloodapi:problem:$kind" \
        '.status == $status and .type == $kind and .requestId == $id' "$work/$label.json" >/dev/null
}
post=(-H 'Content-Type: application/json' -d '{"source":"backlog"}')

stage=reject-before-debit
before=$(inspect GET quota:acme)
request a anonymous acme/exports anonymous "${post[@]}" -H 'X-BloodAPI-Subject: alice'
expect_status anonymous 401
request b alice beta/exports foreign "${post[@]}"
expect_status foreign 404
request b bob acme/exports malformed -H 'Content-Type: application/json' -d '{'
expect_status malformed 400
[[ $(inspect GET quota:acme) == "$before" ]]
[[ -z $(inspect INFO commandstats | grep '^cmdstat_eval:' || :) ]]

stage=contention
request a alice acme/exports alice -H 'Content-Type: Application/JSON; charset=utf-8' -d '{"source":"backlog"}' & a=$!
request b bob acme/exports bob "${post[@]}" & b=$!
wait "$a"; wait "$b"
if [[ $(<"$work/alice.status") == 200 ]]; then
    winner=alice; loser=bob; peer=b
else
    winner=bob; loser=alice; peer=a
fi
expect_status "$winner" 200
jq -e '.exported == 1' "$work/$winner.json" >/dev/null
problem "$loser" 429 quota-exhausted
[[ $(header_count "$loser" retry-after) == 1 ]]
retry=$(header "$loser" retry-after)
[[ $retry =~ ^[1-9][0-9]{0,5}$ ]]
((retry >= reset - high && retry <= reset - low))
[[ $(inspect GET quota:acme | jq -c '[.meters[]] | sort') == '[1,1]' ]]
handler_count() { grep -h '^EXPORT_HANDLER_ENTER ' "$work/"{a,b}/app.log | wc -l; }
[[ $(handler_count) -eq 1 ]]

stage=usage-and-isolation
request "$peer" "$winner" 'acme/usage/self?route=exports' usage
expect_status usage 200
jq -e --arg reset "$(date -u -d "@$reset" +%FT%TZ)" \
    '. == {limit:100,used:1,remaining:99,resets_at:$reset}' "$work/usage.json" >/dev/null
request b bob beta/exports independent "${post[@]}"
expect_status independent 200
[[ $(inspect GET quota:beta | jq -c '[.meters[]] | sort') == '[1,1]' ]]

stage=outage
# Stop only Redis; the separate authority and the private IPC socket remain alive.
store_signal() { "$engine" exec "$redis" sh -ec 'pid=$(cat /tmp/store.pid); test "$pid" -gt 1; kill "-$1" "$pid"' _ "$1"; }
store_signal STOP
request a bob beta/exports out-a "${post[@]}"
request b bob beta/exports out-b "${post[@]}"
problem out-a 503 service-unavailable
problem out-b 503 service-unavailable
[[ $(header_count out-a retry-after) == 0 && $(header_count out-b retry-after) == 0 ]]
[[ $(handler_count) -eq 2 ]]
store_signal CONT
request a bob beta/exports resumed "${post[@]}"
expect_status resumed 200
[[ $(inspect GET quota:beta | jq -c '[.meters[]] | sort') == '[2,2]' ]]
printf 'PASS: two authenticated replicas shared one slot; quota 429, tenant isolation, outage 503 before work, and capacity release verified\n'

stage=committed-reply-loss
eval_count() { inspect INFO commandstats | awk -F'[=,]' '/^cmdstat_eval:calls=/{ print $2 }'; }
before=$(eval_count)
touch "$work/ipc/drop-next"
request b bob beta/exports gone "${post[@]}"
problem gone 503 service-unavailable
[[ $(header_count gone retry-after) == 0 && -f $work/ipc/dropped ]]
[[ $(eval_count) == "$((before + 1))" ]]
[[ $(inspect GET quota:beta | jq -c '[.meters[]] | sort') == '[3,3]' ]]
[[ $(handler_count) -eq 3 ]]
request b bob beta/exports afterwards "${post[@]}"
expect_status afterwards 200
[[ $(inspect GET quota:beta | jq -c '[.meters[]] | sort') == '[4,4]' ]]
printf 'PASS: lost committed reply was not retried or sent to a handler; capacity was released\n'

stage=in-window-policy-downgrade
request a bob gamma/exports before-cut "${post[@]}"
expect_status before-cut 200
jq -e '.exported == 1' "$work/before-cut.json" >/dev/null
request b bob 'gamma/usage/self?route=exports' usage-before-cut
expect_status usage-before-cut 200
jq -e --arg reset "$(date -u -d "@$reset" +%FT%TZ)" \
    '. == {limit:10000,used:1,remaining:9999,resets_at:$reset}' "$work/usage-before-cut.json" >/dev/null

original=$(inspect GET quota:gamma)
jq -e '.policy.tenant_limit == 2 and ([.meters[]] | sort) == [1,1]' <<<"$original" >/dev/null
policy=$(jq -c '.policy | .principals[].override = 1' <<<"$original")
entries=$(handler_count)
calls=$(eval_count)
touch "$work/ipc/hold-next"
request b bob gamma/exports stale "${post[@]}" --max-time 16 & stale=$!
for _ in {1..40}; do
    [[ -f $work/ipc/held || -f $work/ipc/hold-interrupted ]] && break
    sleep .05
done
[[ -f $work/ipc/held && ! -f $work/ipc/hold-interrupted && $(eval_count) == "$calls" && $(handler_count) -eq entries ]]

# Publish only in the isolated fixture; neither replica gets Redis credentials.
updated=$(timeout 5 "$engine" exec --user "$uid:$gid" "$redis" sh -eu -c '
    REDISCLI_AUTH=$(cat /tmp/authority.secret) exec redis-cli --user authority -e --raw -s /tmp/store.sock \
        --eval /tmp/transition.lua quota:gamma , update gamma 1 "$@"
' _ "$week" "$low" "$high" "$policy")
[[ $updated == 'updated' ]]
kill -USR2 "$relay"
if ! wait "$stale" || [[ -f $work/ipc/hold-interrupted ]]; then
    echo 'Held replica request closed before the policy witness completed' >&2
    exit 1
fi
problem stale 503 service-unavailable
[[ $(header_count stale retry-after) == 0 ]]
grep -Fxq "EXPORT_AUTHORITY_STALE $(header stale x-request-id) gamma bob 1" "$work/b/app.log"
[[ $(eval_count) == "$((calls + 2))" && $(handler_count) -eq entries ]]
current=$(inspect GET quota:gamma)
jq -e --argjson original "$original" --argjson policy "$policy" \
    '.revision == 2 and .policy == $policy and .meters == $original.meters' <<<"$current" >/dev/null

for replica in a b; do
    request "$replica" bob 'gamma/usage/self?route=exports' "cut-usage-$replica"
    expect_status "cut-usage-$replica" 200
    jq -e --slurpfile before "$work/usage-before-cut.json" \
        '. == ($before[0] + {limit:1,remaining:0})' "$work/cut-usage-$replica.json" >/dev/null
    request "$replica" bob gamma/exports "cut-$replica" "${post[@]}"
    problem "cut-$replica" 429 quota-exhausted
    [[ $(header_count "cut-$replica" retry-after) == 1 ]]
    retry=$(header "cut-$replica" retry-after)
    [[ $retry =~ ^[1-9][0-9]{0,5}$ ]]
    ((retry >= reset - high && retry <= reset - low))
done
[[ $(inspect GET quota:gamma) == "$current" && $(handler_count) -eq entries ]]
printf 'PASS: policy 10000 -> 1 kept used=1 and the weekly reset; stale in-flight request returned 503 before work, both fresh replicas returned 429\n'
