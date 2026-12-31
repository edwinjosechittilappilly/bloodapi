#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
blood=${BLOOD:-blood}
if [ "$(id -u)" = 0 ]; then echo 'Run the fixture as an unprivileged user' >&2; exit 2; fi
if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] || [ ! -r /etc/os-release ]; then
    echo 'Unsupported gateway profile: requires Ubuntu 24.04 x86-64' >&2; exit 2
fi
. /etc/os-release
if [ "${ID:-}" != ubuntu ] || [ "${VERSION_ID:-}" != 24.04 ]; then
    echo 'Unsupported gateway profile: requires Ubuntu 24.04 x86-64' >&2; exit 2
fi
for tool in curl dpkg-deb jq lsof openssl sudo timeout "${CONTAINER_ENGINE:-docker}"; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 2; }
done
umask 077
work=$(mktemp -d /tmp/bae.XXXXXXXX)
app_pid= direct_pid= proxy_pid= peer_binary=
. "$here/issuer.sh"
. "$here/token-lifecycle.sh"

stop_child() {
    [ -n "$1" ] || return 0
    kill "$1" 2>/dev/null || :
    n=0
    while kill -0 "$1" 2>/dev/null && [ "$n" -lt 40 ]; do n=$((n + 1)); sleep .05; done
    if kill -0 "$1" 2>/dev/null; then kill -KILL "$1" 2>/dev/null || :; fi
    wait "$1" 2>/dev/null || :
}
cleanup() {
    replay_status=$?
    trap - EXIT HUP INT TERM
    stop_child "$proxy_pid"
    stop_child "$direct_pid"
    stop_child "$app_pid"
    if ! issuer_stop; then
        [ "$replay_status" -ne 0 ] || replay_status=1
    fi
    if [ -n "$peer_binary" ]; then rm -f "$peer_binary"; fi
    rm -r "$work"
    exit "$replay_status"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

sh "$here/nginx-package.sh" "$work/nginx.deb"
dpkg-deb -x "$work/nginx.deb" "$work/nginx-root"
nginx=$work/nginx-root/usr/sbin/nginx
"$nginx" -V 2>&1 | grep -q -- --with-http_auth_request_module || { echo 'Pinned nginx lacks HTTP auth_request or required libraries' >&2; exit 2; }

wait_for_log() {
    n=0
    until grep -Eq "$1" "$2"; do
        if ! kill -0 "$3" 2>/dev/null || [ "$n" -ge 120 ]; then
            echo 'Blood fixture did not start' >&2
            cat "$2" >&2
            exit 1
        fi
        n=$((n + 1)); sleep .05
    done
}

call_edge() (
    path=$1
    if [ "$#" -eq 2 ]; then
        printf 'Authorization: Bearer %s\n' "$2" > "$work/request.headers"
        set -- -H "@$work/request.headers"
    else
        set --
    fi
    curl --noproxy '*' -sS --connect-timeout 1 --max-time 2 -o "$work/body" -D "$work/headers" -w '%{http_code}' \
        -H 'X-BloodAPI-Subject: forged' -H 'X-BloodAPI-Subject: duplicate' -H 'X_BloodAPI_Subject: underscore' \
        -H 'X-Forwarded-User: forwarded' -H 'X-Forwarded-Host: spoofed.invalid' \
        "$@" "$edge_url$path"
)

handler_calls() { awk '/^TICKET_HANDLER_ENTER$/{ n++ } END{ print n+0 }' "$work/app.log"; }
app_requests() { awk '/^APP_TICKET_REQUEST$/{ n++ } END{ print n+0 }' "$work/app.log"; }

expect_protected() (
    expected=$1; shift
    before=$(handler_calls)
    before_app=$(app_requests)
    actual=$(call_edge /tickets/42 "$@") || exit 1
    if [ "$actual" != "$expected" ]; then
        printf 'Protected ticket: expected %s, got %s\n' "$expected" "$actual" >&2
        grep -E 'auth request unexpected status|upstream timed out|connect\(\) failed' "$work/error.log" >&2 || :
        exit 1
    fi
    case "$actual" in
        200)
            test "$(cat "$work/body")" = agent-demo || exit 1
            test "$(handler_calls)" -eq "$((before + 1))" || exit 1
            test "$(app_requests)" -eq "$((before_app + 1))" || exit 1
            ;;
        401|503)
            test "$(handler_calls)" -eq "$before" || exit 1
            test "$(app_requests)" -eq "$before_app" || exit 1
            request_id=$(awk 'tolower($1)=="x-request-id:" {gsub("\r","",$2); print $2}' "$work/headers")
            [ -n "$request_id" ] || exit 1
            jq -e --arg id "$request_id" --argjson status "$actual" '.status == $status and .requestId == $id' "$work/body" >/dev/null || exit 1
            if [ "$actual" = 401 ]; then grep -qi '^WWW-Authenticate: Bearer ' "$work/headers" || exit 1; fi
            ;;
        *) exit 2 ;;
    esac
)

expect_verification_faults() {
    before_faults=$(handler_calls)
    test "$(call_edge /tickets/500 "$1")" = 500
    test "$(handler_calls)" -eq "$((before_faults + 1))"
    sed 's|http://hydra:4444/|http://untrusted.invalid/|' "$work/oathkeeper.yml" > "$work/wrong-issuer.yml"
    issuer_suspend_verifier
    issuer_copy "$work/wrong-issuer.yml" /tmp/config.yml
    issuer_resume_verifier
    expect_protected 401 "$1"
    issuer_suspend_verifier
    issuer_copy "$work/oathkeeper.yml" /tmp/config.yml
    issuer_resume_verifier
    expect_protected 200 "$1"
    echo 'PASS active access token refused with a different pinned issuer'
    jq '.[0].mutators = [{"handler":"noop"}]' "$work/rules.json" > "$work/missing-subject.json"
    issuer_suspend_verifier
    issuer_copy "$work/missing-subject.json" /tmp/rules.json
    issuer_resume_verifier
    expect_protected 503 "$1"
    issuer_suspend_verifier
    issuer_copy "$work/rules.json" /tmp/rules.json
    issuer_resume_verifier
    expect_protected 200 "$1"
    echo 'PASS verifier success with no subject returns 503 before the Blood listener'
    "$issuer_engine" pause "$issuer_verifier" >/dev/null
    pause_result=0
    expect_protected 503 "$1" || pause_result=$?
    "$issuer_engine" unpause "$issuer_verifier" >/dev/null
    test "$pause_result" -eq 0
    grep -q 'upstream timed out.*while reading response header from upstream' "$work/error.log"
    issuer_suspend_verifier
    expect_protected 503 "$1"
    test "$(call_edge /health/live)" = 200
    issuer_resume_verifier
    expect_protected 200 "$1"
    echo 'PASS verifier timeout and outage return 503 without handler entry; application 500 stays 500'
}

(
    cd "$here"
    "$blood" pkg fetch
    "$blood" --frozen build gateway_fixture.main -o "$work/listener"
)
"$work/listener" "$work/app.sock" > "$work/app.log" 2>&1 & app_pid=$!
wait_for_log '^UNIX$' "$work/app.log" "$app_pid"
test -S "$work/app.sock"
test "$(curl --noproxy '*' -fsS --max-time 2 --unix-socket "$work/app.sock" http://localhost/health/live)" = live
"$work/listener" direct > "$work/direct.log" 2>&1 & direct_pid=$!
wait_for_log '^PORT [0-9]+$' "$work/direct.log" "$direct_pid"
direct_port=$(sed -n 's/^PORT //p' "$work/direct.log")
status=$(curl --noproxy '*' -sS --max-time 2 -o /dev/null -w '%{http_code}' \
    -H 'X-BloodAPI-Subject: agent-demo' "http://127.0.0.1:$direct_port/tickets/42")
test "$status" = 401
if grep -q '^TICKET_HANDLER_ENTER$' "$work/direct.log"; then
    echo 'Direct assertion entered the protected handler' >&2
    exit 1
fi
echo 'PASS direct HTTP assertion ignored; private Unix listener reachable by gateway UID'

issuer_start
printf 'Gateway fixture: %s (Ubuntu 1.24.0-2ubuntu7.23 amd64)\n' "$("$nginx" -v 2>&1)"
attempt=0
while :; do
    attempt=$((attempt + 1))
    proxy_port=$("$work/listener" free-port 2>&1)
    sh "$here/gateway-nginx.sh" "$work/app.sock" "$proxy_port" "$decision_url" > "$work/nginx.conf"
    "$nginx" -p "$work/" -c "$work/nginx.conf" -g 'daemon off;' > "$work/nginx.log" 2>&1 & proxy_pid=$!
    n=0
    while kill -0 "$proxy_pid" 2>/dev/null && [ "$n" -lt 100 ]; do
        if [ -f "$work/nginx.pid" ] && [ "$(cat "$work/nginx.pid")" = "$proxy_pid" ] &&
            lsof -nP -a -p "$proxy_pid" -iTCP@127.0.0.1:"$proxy_port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then
            break 2
        fi
        n=$((n + 1)); sleep .05
    done
    if [ "$attempt" -ge 3 ] || ! grep -q 'Address already in use' "$work/nginx.log"; then
        cat "$work/nginx.log" >&2
        exit 1
    fi
    stop_child "$proxy_pid"; proxy_pid=
done
edge_url=http://127.0.0.1:$proxy_port
test "$(call_edge /health/live)" = 200
test "$(cat "$work/body")" = live
expect_protected 401
echo 'PASS missing credentials refused; public health strips assertion headers'
expect_protected 401 invalid-synthetic-token
echo 'PASS invalid credential refused'
tokens_replay

if ! sudo -n -u nobody id -u > "$work/other-uid" || [ "$(cat "$work/other-uid")" = "$(id -u)" ]; then
    echo 'Passwordless sudo to nobody is required for the wrong-UID check' >&2
    exit 2
fi
test "$(curl --noproxy '*' -fsS --max-time 2 --unix-socket "$work/app.sock" http://localhost/health/live)" = live
peer_binary=$(mktemp /tmp/bae-peer.XXXXXXXX)
install -m 755 "$work/listener" "$peer_binary"
test "$("$peer_binary" check-unix-permission "$work/app.sock" 2>&1)" = UNIX_CONNECTED
test "$(timeout 3 sudo -n -u nobody "$peer_binary" check-unix-permission "$work/app.sock" 2>&1)" = UNIX_PERMISSION_DENIED
echo 'PASS private Unix socket denies a different UID with EACCES while the owner connects'
