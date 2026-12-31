#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-quota-replay.XXXXXXXX")
runner= socket=
cleanup() {
    if [ -n "$runner" ]; then kill -TERM "$runner" 2>/dev/null || :; wait "$runner" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
start() {
    : >"$work/listener"
    /bin/sh "$here/run.sh" issuer "$1" >"$work/listener" 2>&1 & runner=$!
    tries=0
    while ! grep -q '^UNIX ' "$work/listener"; do
        if ! kill -0 "$runner" 2>/dev/null || [ "$tries" -ge 200 ]; then cat "$work/listener" >&2; return 1; fi
        tries=$((tries + 1)); sleep .1
    done
    socket=$(sed -n 's/^UNIX //p' "$work/listener")
    [ -S "$socket" ]
}
stop() {
    kill -TERM "$runner"
    wait "$runner" || :
    runner=
    [ ! -S "$socket" ]
}
request() {
    expected=$1 subject=$2 path=$3; shift 3
    code=$(curl --silent --show-error --max-time 4 --unix-socket "$socket" \
        --dump-header "$work/headers" --output "$work/body" --write-out '%{http_code}' \
        --header "X-BloodAPI-Subject: $subject" "$@" "http://localhost$path")
    if [ "$code" != "$expected" ]; then
        printf 'Expected %s for %s, got %s\n' "$expected" "$path" "$code" >&2
        cat "$work/body" >&2
        return 1
    fi
}
submit() {
    request "$1" "$2" "$3" --header 'Content-Type: application/json' --data-binary "$4"
}
header() { awk -v name="$1" 'tolower($1) == (name ":") { gsub(/\r/, "", $2); print $2 }' "$work/headers"; }
problem() {
    id=$(header x-request-id)
    jq -e --arg id "$id" --arg kind "urn:bloodapi:problem:$1" \
        '.type == $kind and (.requestId == $id and ($id | test("^[0-9a-f]{32}$")))' "$work/body" >/dev/null
}
usage() {
    request 200 "$1" "/tenants/$2/usage/self?route=exports"
    jq -e --argjson limit "$3" --argjson used "$4" \
        '.limit==$limit and .used==$used and .remaining==($limit-$used) and (.resets_at | type=="string" and length>0)' "$work/body" >/dev/null
}
acme=/tenants/acme/exports
beta=/tenants/beta/exports
self='/tenants/acme/usage/self?route=exports'
start normal
usage alice acme 2 0
usage bob beta 10000 0
request 401 '' "$self"
request 404 bob "$self"
problem not-found
submit 422 alice "$acme" '{"source":1}'
submit 422 alice "$acme" '{"source":"a","source":"b"}'
submit 404 bob "$acme" '{"source":"batch"}'
usage alice acme 2 0
submit 200 alice "$acme" '{"source":"batch"}'
jq -e '.exported == 1' "$work/body" >/dev/null
usage alice acme 2 1
submit 500 alice "$acme" '{"source":"fail"}'
usage alice acme 2 2
submit 429 alice "$acme" '{"source":"batch"}'
problem quota-exhausted
retry=$(header retry-after)
[ "$retry" -ge 1 ] && [ "$retry" -le 604800 ]
usage alice acme 2 2
submit 200 bob "$beta" '{"source":"batch"}'
usage bob beta 10000 1
stop
printf 'PASS local quota: known reset, free self usage, tenant isolation, no charge before admission and admitted failure charged\n'
start overloaded
submit 503 alice "$acme" '{"source":"batch"}'
problem service-unavailable
[ -z "$(header retry-after)" ]
request 404 bob "$self"
problem not-found
stop
printf 'PASS local overload: no quota Retry-After, current authorization still conceals peer usage\n'
