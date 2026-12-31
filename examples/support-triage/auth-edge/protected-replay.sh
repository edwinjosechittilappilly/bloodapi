#!/bin/sh
set +x
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../../.." && pwd)
blood=${BLOOD:-blood}
if [ "${BLOODAPI_PROTECTED_PROMPT_STREAMS:-}" = 1 ]; then
    if [ "${BLOODAPI_PROTECTED_CORE:-}" != 1 ] || [ "${BLOODAPI_PROMPT_DELTAS_APPROVED:-}" != 1 ] ||
       [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ] || [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ] ||
       [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ] || [ "${BLOODAPI_PROTECTED_MCP:-}" = 1 ]; then
        echo 'Prompt streams require core and approved deltas, without other profiles' >&2; exit 2
    fi
fi
if [ "${BLOODAPI_PROTECTED_MCP:-}" = 1 ] && { [ "${BLOODAPI_PROTECTED_CORE:-}" = 1 ] || [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ] || [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ] || [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ]; }; then
    echo 'MCP replay requires its separate listener mode' >&2; exit 2
fi
if [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ] && { [ "${BLOODAPI_PROTECTED_CORE:-}" != 1 ] || [ "${BLOODAPI_PROTECTED_STREAMS:-}" != 1 ] || [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ]; }; then
    echo 'Cache replay requires protected core and streams without prompts' >&2; exit 2
fi
if [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ] && [ "${BLOODAPI_PROTECTED_CORE:-}" != 1 ]; then
    echo 'Prompt replay requires protected core mode' >&2; exit 2
fi
if [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ] && [ "${BLOODAPI_PROTECTED_CORE:-}" != 1 ]; then
    echo 'Protected streams require BLOODAPI_PROTECTED_CORE=1' >&2; exit 2
fi
if [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ] && [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ]; then
    echo 'Prompt and stream replay modes are mutually exclusive' >&2; exit 2
fi
export BLOODAPI_PROMPT_TEMPLATE="$here/prompt-revisions/triage-1.template"
export BLOODAPI_PROMPT_SCHEMA="$here/prompt-revisions/triage-1.schema.json"
if [ "$(id -u)" = 0 ] || [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] || [ ! -r /etc/os-release ]; then
    echo 'Protected replay requires an unprivileged Ubuntu 24.04 x86-64 host' >&2; exit 2
fi
. /etc/os-release
if [ "${ID:-}" != ubuntu ] || [ "${VERSION_ID:-}" != 24.04 ]; then
    echo 'Protected replay requires Ubuntu 24.04 x86-64' >&2; exit 2
fi
for tool in "$blood" cmp curl dpkg-deb jq lsof openssl pkill sudo timeout "${CONTAINER_ENGINE:-docker}"; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 2; }
done
umask 077
work=$(mktemp -d /tmp/bap.XXXXXXXX)
app_pid= proxy_pid= mismatch_pid= stream_curl_pid= socket= peer_binary=
stage=setup
BLOODAPI_PROTECTED_TICKETS=1
. "$here/issuer.sh"
. "$here/token-lifecycle.sh"
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ "$result" -ne 0 ]; then
        printf 'Protected replay failed: stage=%s exit=%s\n' "$stage" "$result" >&2
        case "$stage" in
            prompt_stream_stress_*)
                if [ -e "$work/stress-ready" ]; then echo 'STRESS_DIAG reader_ready=1' >&2; else echo 'STRESS_DIAG reader_ready=0' >&2; fi
                if [ -n "$stream_curl_pid" ] && kill -0 "$stream_curl_pid" 2>/dev/null; then echo 'STRESS_DIAG reader_alive=1' >&2; else echo 'STRESS_DIAG reader_alive=0' >&2; fi
                if [ -n "$app_pid" ] && kill -0 "$app_pid" 2>/dev/null; then echo 'STRESS_DIAG listener_alive=1' >&2; else echo 'STRESS_DIAG listener_alive=0' >&2; fi
                if [ -n "$proxy_pid" ] && kill -0 "$proxy_pid" 2>/dev/null; then echo 'STRESS_DIAG proxy_alive=1' >&2; else echo 'STRESS_DIAG proxy_alive=0' >&2; fi
                if [ -f "$work/stress-app.log" ]; then
                    grep -E '^PROMPT_SSE (attempts|completions|joined|active|idle|absolute|cancelled|finals|fulls|write_timeouts)=[0-9]+$' "$work/stress-app.log" | tail -40 >&2 || :
                fi
                if [ -f "$work/stress-reader.err" ]; then grep -Ex 'EOF_INCOMPLETE|STRESS_RECV_WINDOW=[1-9][0-9]*|STRESS_RCVBUF=[1-9][0-9]*' "$work/stress-reader.err" >&2 || :; fi
                if [ -f "$work/stress-error.log" ] && grep -Eq 'client timed out .*while sending (response )?to client.*request: "POST /prompts/ticket-classification/events HTTP/1\.[01]"' "$work/stress-error.log"; then
                    echo 'STRESS_DIAG proxy_write_timeout=1' >&2
                fi
                ;;
        esac
    fi
    [ -z "$stream_curl_pid" ] || kill "$stream_curl_pid" 2>/dev/null || :
    [ -z "$stream_curl_pid" ] || wait "$stream_curl_pid" 2>/dev/null || :
    [ -z "$proxy_pid" ] || kill "$proxy_pid" 2>/dev/null || :
    [ -z "$mismatch_pid" ] || kill "$mismatch_pid" 2>/dev/null || :
    [ -z "$mismatch_pid" ] || wait "$mismatch_pid" 2>/dev/null || :
    if [ -n "$app_pid" ]; then
        kill "$app_pid" 2>/dev/null || :
        timeout 10 tail --pid="$app_pid" -f /dev/null || kill -KILL "$app_pid" 2>/dev/null || :
        wait "$app_pid" 2>/dev/null || :
    fi
    issuer_stop || result=1
    [ -z "$peer_binary" ] || rm -f "$peer_binary"
    if [ -n "$socket" ] && [ -d "${socket%/*}" ]; then
        rm -f "$socket"
        rmdir "${socket%/*}" || result=1
    fi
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
# The opt-in FFI provider is staged beside the current library; the committed
# workspace and the library's package permissions remain unchanged.
stage=$work/stage
mkdir -p "$stage/fixture"
cp "$root/package.blood" "$here/private-listener/package.lock" "$stage/"
cp -R "$root/src" "$stage/src"
cp "$here/private-listener/"*.blood "$stage/fixture/"
cp "$root/examples/support-triage/compat/replay_wire.blood" "$stage/fixture/"
printf 'namespace triage_replay\npub enum ProbeError { Unexpected { stage: str } }\n' > "$stage/fixture/probe_error.blood"
# The loopback consumer now declares tls directly, so its .Fs grant belongs to
# the fixture package, not to the staged workspace's transitive http dependency.
sed -e 's/members: \["\."\]/members: [".", "fixture"]/' \
    -e '/Grant { via: \["http", "tls"\]/d' "$root/workspace.blood" > "$stage/workspace.blood"
(
    cd "$stage"
    "$blood" pkg fetch
    cmp package.lock "$here/private-listener/package.lock"
    "$blood" --frozen build protected_listener.main -o "$work/protected-listener"
)
if [ "${BLOODAPI_PROTECTED_CORE:-}" = 1 ]; then
    (cd "$stage" && "$blood" --frozen build core_edge_consumer.main -o "$work/core-consumer")
fi
if [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ]; then
    (cd "$stage" && "$blood" --frozen build prompt_edge_consumer.main -o "$work/prompt-consumer")
    (cd "$stage" && "$blood" --frozen build prompt_fixture_openapi.main -o "$work/prompt-openapi")
    "$work/prompt-openapi" > "$work/prompt-openapi.json"
    jq -e '.paths | keys == ["/prompts/ticket-classification"]' "$work/prompt-openapi.json" >/dev/null
fi
if [ "${BLOODAPI_PROTECTED_PROMPT_STREAMS:-}" = 1 ]; then
    (cd "$stage" && "$blood" --frozen build prompt_stream_fixture_openapi.main -o "$work/prompt-stream-openapi")
    "$work/prompt-stream-openapi" > "$work/prompt-stream-openapi.json"
    jq -e '
        .paths["/prompts/ticket-classification"].post as $json |
        .paths["/prompts/ticket-classification/events"].post as $stream |
        $stream.operationId == "streamClassifyTicket" and
        ($json.responses["200"].content["application/json"].schema | type == "object") and
        ($stream.requestBody.content["application/json"].schema | type == "object") and
        ($stream.responses["200"].content | has("application/json") | not) and
        ($stream.responses["200"].content["text/event-stream"].schema.oneOf as $events |
            ($events | length == 3) and
            ([$events[].properties.event.const] | sort == ["error", "final", "partial"]) and
            ([$events[] | select(.properties.event.const == "partial") | .properties.data.properties.delta.type] == ["string"]) and
            ([$events[] | select(.properties.event.const == "error") | .properties.data.properties.code.type] == ["string"]))
    ' "$work/prompt-stream-openapi.json" >/dev/null
fi
if [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ]; then
    (cd "$stage" && "$blood" --frozen build stream_edge_consumer.main -o "$work/stream-consumer")
    (cd "$stage" && "$blood" --frozen build bap_c06_reader.main -o "$work/slow-reader")
fi
if [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ]; then
    clang -std=c11 -O2 -Wall -Wextra -Werror "$here/private-listener/cache_wire.c" -o "$work/cache-wire"
    (cd "$stage" && "$blood" --frozen build cache_fixture_openapi.main -o "$work/cache-openapi")
    "$work/cache-openapi" > "$work/cache-openapi.json"
    jq -e '
        .paths["/categories"].get as $catalog |
        .paths["/tenants/{tenant_id}/tickets/{id}"].get as $ticket |
        all([$catalog, $ticket][];
            (.responses["200"].content["application/json"].schema | type == "object") and
            (.responses["304"].description | type == "string" and length > 0) and
            (.responses["304"] | has("content") | not)) and
        $catalog.security == [] and $ticket.security == [{"bearerAuth":[]}]
    ' "$work/cache-openapi.json" >/dev/null
fi
cat > "$stage/fixture/unprovided.blood" <<'EOF'
namespace unprovided
pub fn main() -> u8 {
    provide { std.sys.Host } {
        let outcome: Option<()> = try bloodapi.run_protected_ticket_fixture("issuer")
        if outcome is .Some { 0u8 } else { 1u8 }
    }
}
EOF
if (cd "$stage" && "$blood" --frozen build unprovided.main -o "$work/unprovided") >"$work/refusal.log" 2>&1; then
    echo 'Protected fixture built without its private directory capability' >&2; exit 1
fi
grep -q 'ProtectedSocketDirectory' "$work/refusal.log"
rm "$stage/fixture/unprovided.blood"
if [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ]; then
    cat > "$stage/fixture/unprovided.blood" <<'EOF'
namespace unprovided
pub fn main() -> u8 {
    provide { std.sys.Host } {
        let outcome: Option<()> = try bloodapi.run_protected_prompt_fixture("issuer", "template", "schema")
        if outcome is .Some { 0u8 } else { 1u8 }
    }
}
EOF
    if (cd "$stage" && "$blood" --frozen build unprovided.main -o "$work/unprovided") >"$work/refusal.log" 2>&1; then
        echo 'Prompt fixture built without its private directory capability' >&2; exit 1
    fi
    grep -q 'ProtectedSocketDirectory' "$work/refusal.log"
    rm "$stage/fixture/unprovided.blood"
    cp "$BLOODAPI_PROMPT_TEMPLATE" "$work/altered.template"
    printf '\n' >> "$work/altered.template"
    if BLOODAPI_PROMPT_TEMPLATE="$work/altered.template" "$work/protected-listener" 'http://hydra:4444/' >"$work/altered.log" 2>&1; then
        echo 'Prompt fixture accepted an altered revision' >&2; exit 1
    fi
    if grep -q '^UNIX ' "$work/altered.log"; then
        echo 'Prompt fixture bound a socket before rejecting an altered revision' >&2; exit 1
    fi
    cp "$BLOODAPI_PROMPT_SCHEMA" "$work/altered.schema.json"
    printf '\n' >> "$work/altered.schema.json"
    if BLOODAPI_PROMPT_SCHEMA="$work/altered.schema.json" "$work/protected-listener" 'http://hydra:4444/' >"$work/altered.log" 2>&1; then
        echo 'Prompt fixture accepted an altered schema' >&2; exit 1
    fi
    if grep -q '^UNIX ' "$work/altered.log"; then
        echo 'Prompt fixture bound a socket before rejecting an altered schema' >&2; exit 1
    fi
fi
mkdir "$work/public" "$work/wrong-owner"
chmod 777 "$work/public"
sudo -n chown nobody "$work/wrong-owner"
ln -s "$work/public" "$work/link"
for override in "$work/public/app.sock" "$work/wrong-owner/app.sock" "$work/link/app.sock"; do
    if "$work/protected-listener" 'http://hydra:4444/' "$override" >"$work/rejected.log" 2>&1; then
        echo 'Listener accepted a caller-supplied socket path' >&2; exit 1
    fi
    test ! -e "$override"
done
if [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ]; then
    BLOODAPI_CACHE_CONTROL_DIR=$work/cache-control
    export BLOODAPI_CACHE_CONTROL_DIR
    mkdir "$BLOODAPI_CACHE_CONTROL_DIR"
fi
if [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ]; then
    BLOODAPI_SSE_CONTROL_DIR=$work/stream-control
    BLOODAPI_SSE_FIXTURE_MODE=hold
    export BLOODAPI_SSE_CONTROL_DIR BLOODAPI_SSE_FIXTURE_MODE
    mkdir "$BLOODAPI_SSE_CONTROL_DIR"
fi
if [ "${BLOODAPI_PROTECTED_PROMPT_STREAMS:-}" = 1 ]; then
    clang -std=c11 -O2 -Wall -Wextra -Werror "$here/prompt-slow-reader.c" -o "$work/prompt-slow-reader"
    BLOODAPI_PROMPT_SSE_CONTROL_DIR=$work/prompt-stream-control
    export BLOODAPI_PROMPT_SSE_CONTROL_DIR
    mkdir "$BLOODAPI_PROMPT_SSE_CONTROL_DIR"
fi
TMPDIR="$work/public" "$work/protected-listener" 'http://hydra:4444/' >"$work/app.log" 2>&1 & app_pid=$!
n=0
until grep -q '^UNIX /tmp/bloodapi-[0-9a-f]*/app.sock$' "$work/app.log"; do
    if ! kill -0 "$app_pid" 2>/dev/null || [ "$n" -ge 120 ]; then cat "$work/app.log" >&2; exit 1; fi
    n=$((n + 1)); sleep .05
done
socket=$(sed -n 's/^UNIX //p' "$work/app.log")
test -S "$socket"
test "$(stat -c '%a' "${socket%/*}")" = 700
peer_binary=$(mktemp /tmp/bap-peer.XXXXXXXX)
install -m 755 "$work/listener" "$peer_binary"
test "$("$peer_binary" check-unix-permission "$socket" 2>&1)" = UNIX_CONNECTED
test "$(timeout 3 sudo -n -u nobody "$peer_binary" check-unix-permission "$socket" 2>&1)" = UNIX_PERMISSION_DENIED
# A malformed value remains a present forbidden header even when it is not UTF-8.
invalid_header=$(printf 'X-Forwarded-User: \377')
direct_path=/tenants/one/tickets/1
[ "${BLOODAPI_PROTECTED_CORE:-}" != 1 ] || direct_path='/tenants/acme/usage/self?route=evaluate'
if [ "${BLOODAPI_PROTECTED_MCP:-}" = 1 ]; then
    direct_path=/mcp
    status=$(curl --noproxy '*' --unix-socket "$socket" -sS --max-time 3 -o /dev/null -w '%{http_code}' \
        -H 'X-BloodAPI-Subject: agent-demo' -H "$invalid_header" -X POST "http://localhost$direct_path")
else
    status=$(curl --noproxy '*' --unix-socket "$socket" -sS --max-time 3 -o /dev/null -w '%{http_code}' \
        -H 'X-BloodAPI-Subject: agent-demo' -H "$invalid_header" "http://localhost$direct_path")
fi
test "$status" = 401
issuer_start
proxy_port=$("$work/listener" free-port 2>&1)
if [ "${BLOODAPI_PROTECTED_MCP:-}" = 1 ]; then
    sh "$here/mcp-gateway-nginx.sh" "$socket" "$proxy_port" "$decision_url" > "$work/nginx.conf"
else
    sh "$here/protected-gateway-nginx.sh" "$socket" "$proxy_port" "$decision_url" > "$work/nginx.conf"
fi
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
# Independent synthetic reader: only this subject can witness tenant two.
witness_secret=fixture-witness-secret-only
curl --noproxy '*' -fsS --max-time 10 -H 'Content-Type: application/json' \
    -d "{\"client_id\":\"bob\",\"client_secret\":\"$witness_secret\",\"grant_types\":[\"client_credentials\"],\"response_types\":[\"token\"],\"scope\":\"tickets:read\",\"audience\":[\"tickets\"],\"token_endpoint_auth_method\":\"client_secret_basic\"}" \
    "$issuer_admin/admin/clients" > "$work/witness-client.json"
curl --noproxy '*' -fsS --max-time 10 -u "bob:$witness_secret" \
    -d 'grant_type=client_credentials&scope=tickets%3Aread&audience=tickets' \
    "$issuer_api/oauth2/token" > "$work/witness-token.json"
witness=$(jq -er '.access_token | select(type == "string" and length > 0)' "$work/witness-token.json")
printf 'Authorization: Bearer %s\n' "$witness" > "$work/witness-auth.header"
if [ "${BLOODAPI_PROTECTED_MCP:-}" = 1 ]; then
    . "$here/mcp-replay.sh"
    exit 0
fi
if [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ]; then
    . "$here/prompt-replay.sh"
    exit 0
fi
if [ "${BLOODAPI_PROTECTED_PROMPT_STREAMS:-}" = 1 ]; then
    . "$here/prompt-stream-replay.sh"
    exit 0
fi
if [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ]; then
    . "$here/cache-replay.sh"
    exit 0
fi
if [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ]; then
    . "$here/stream-replay.sh"
    exit 0
fi
if [ "${BLOODAPI_PROTECTED_CORE:-}" = 1 ]; then
    . "$here/core-replay.sh"
    exit 0
fi
# Directly observe distinct decisions for the same route; the gateway also
# compares this verifier-written marker with the original client method.
for method in GET POST; do
    status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -D "$work/decision.headers" -w '%{http_code}' \
        -H "@$work/auth.header" -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
        -H 'X-Forwarded-Uri: /tenants/one/tickets/1' -H "X-Forwarded-Method: $method" "$decision_url")
    test "$status" = 200
    grep -iq "^X-BloodAPI-Decision-Method: $method$(printf '\r')\$" "$work/decision.headers"
done
request() {
    curl --noproxy '*' -sS --max-time 3 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@"
}

# Adapt the shared issuer lifecycle replay to the protected ticket service.
# Credentials stay in the private work directory, never in the gateway URL.
expect_protected() (
    expected=$1
    printf 'Authorization: Bearer %s\n' "$2" > "$work/lifecycle-auth.header"
    actual=$(request -H "@$work/lifecycle-auth.header" "$edge/tenants/one/tickets/1")
    if [ "$actual" != "$expected" ]; then
        printf 'Protected lifecycle: expected %s, got %s\n' "$expected" "$actual" >&2
        exit 1
    fi
    case "$actual" in
        200) jq -e '.id == 1 and .title == "Changed" and .revision == 2' "$work/body" >/dev/null ;;
        401)
            grep -qi '^WWW-Authenticate: Bearer' "$work/headers"
            jq -e '.status == 401 and (.requestId | type == "string" and length > 0)' "$work/body" >/dev/null
            test "$(request -H "@$work/lifecycle-auth.header" -H 'Content-Type: application/json' \
                -d '{"title":"Rejected credential"}' "$edge/tenants/one/tickets/1")" = 401
            ;;
        503) jq -e '.status == 503 and (.requestId | type == "string" and length > 0)' "$work/body" >/dev/null ;;
        *) exit 2 ;;
    esac
)

expect_verification_faults() {
    printf 'Authorization: Bearer %s\n' "$1" > "$work/lifecycle-auth.header"
    # A renewed credential still uses the application's current tenant grants.
    test "$(request -H "@$work/lifecycle-auth.header" "$edge/tenants/two/tickets/1")" = 404
    test "$(request -H "@$work/lifecycle-auth.header" "$edge/tenants/two/tickets?offset=0&limit=10")" = 404
    test "$(request -H "@$work/lifecycle-auth.header" "$edge/tenants/one/tickets?offset=1&limit=1")" = 200
    jq -e '.tickets | length == 1 and .[0].id == 2' "$work/body" >/dev/null

    sed 's|http://hydra:4444/|http://untrusted.invalid/|' "$work/oathkeeper.yml" > "$work/wrong-issuer.yml"
    issuer_suspend_verifier
    issuer_copy "$work/wrong-issuer.yml" /tmp/config.yml
    issuer_resume_verifier
    expect_protected 401 "$1"
    issuer_suspend_verifier
    issuer_copy "$work/oathkeeper.yml" /tmp/config.yml
    issuer_resume_verifier
    expect_protected 200 "$1"
    issuer_suspend_verifier
    expect_protected 503 "$1"
    issuer_resume_verifier
    expect_protected 200 "$1"
    echo 'PASS renewed credential remains scoped; wrong issuer and verifier outage fail closed'
}
test "$(request "$edge/health/live")" = 200
test "$(request "$edge/health/ready")" = 200
test "$(request -H 'X-BloodAPI-Subject: agent-demo' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H 'Authorization: Bearer invalid-synthetic-token' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H "@$work/auth.header" -H 'X-BloodAPI-Subject: forged' "$edge/tenants/one/tickets/1")" = 200
jq -e '.id == 1 and .title == "First" and .revision == 1' "$work/body" >/dev/null
test "$(request --path-as-is -H "@$work/auth.header" "$edge/tenants/one/tickets/%31")" = 200
jq -e '.id == 1 and .title == "First" and .revision == 1' "$work/body" >/dev/null
test "$(curl --noproxy '*' -sS --max-time 3 -I -o /dev/null -w '%{http_code} %{size_download}' \
    -H "@$work/auth.header" "$edge/tenants/one/tickets/1")" = '200 0'
test "$(curl --noproxy '*' -sS --max-time 3 -I -o /dev/null -w '%{http_code} %{size_download}' \
    "$edge/tenants/one/tickets/1")" = '401 0'
test "$(request -H "@$work/auth.header" "$edge/tenants")" = 404
test "$(request -H "@$work/auth.header" "$edge/tenants/")" = 404
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets?offset=0&limit=10")" = 200
jq -e '.tickets | length == 3' "$work/body" >/dev/null
test "$(request -H "@$work/auth.header" "$edge/tenants/one/unknown")" = 404
test "$(request -H "@$work/auth.header" -X DELETE "$edge/tenants/one/tickets/1")" = 405
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets/not-a-number")" = 422
test "$(request -H 'Content-Type: application/json' -d '{"title":"Denied"}' "$edge/tenants/one/tickets/1")" = 401
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"title":"Changed"}' "$edge/tenants/one/tickets/1")" = 200
jq -e '.title == "Changed" and .revision == 2' "$work/body" >/dev/null
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/two/tickets/1")" = 200
jq -e '.id == 1 and .title == "Other tenant" and .revision == 1' "$work/body" >/dev/null
cp "$work/body" "$work/witness-before.json"
test "$(request -H "@$work/witness-auth.header" -H 'Content-Type: application/json' -d '{"title":"Denied"}' "$edge/tenants/two/tickets/1")" = 403
test "$(request -H "@$work/auth.header" "$edge/tenants/two/tickets/1")" = 404
jq -S 'del(.requestId)' "$work/body" > "$work/cross-read.json"
test "$(request -H "@$work/auth.header" "$edge/tenants/two/tickets/999")" = 404
jq -S 'del(.requestId)' "$work/body" > "$work/absent-read.json"
cmp "$work/cross-read.json" "$work/absent-read.json"
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"title":"Denied"}' "$edge/tenants/two/tickets/1")" = 404
jq -S 'del(.requestId)' "$work/body" > "$work/cross-write.json"
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -d '{"title":"Denied"}' "$edge/tenants/two/tickets/999")" = 404
jq -S 'del(.requestId)' "$work/body" > "$work/absent-write.json"
cmp "$work/cross-write.json" "$work/absent-write.json"
test "$(request -H "@$work/witness-auth.header" "$edge/tenants/two/tickets/1")" = 200
cmp "$work/witness-before.json" "$work/body"
test "$(request -H "@$work/auth.header" "$edge/tenants/two/tickets?offset=0&limit=10")" = 404
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets?offset=1&limit=1")" = 200
jq -e '.tickets | length == 1 and .[0].id == 2' "$work/body" >/dev/null
TOKEN_ACCESS_TTL_SECONDS=${TOKEN_ACCESS_TTL_SECONDS:-30}
tokens_replay
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets/1")" = 200
jq -e '.id == 1 and .title == "Changed" and .revision == 2' "$work/body" >/dev/null
issuer_suspend_verifier
test "$(request "$edge/tenants")" = 404
test "$(request "$edge/tenants/")" = 404
test "$(request "$edge/health/live")" = 200
test "$(request "$edge/health/ready")" = 503
test "$(request -H "@$work/auth.header" "$edge/tenants/one/tickets/1")" = 503
kill -TERM "$app_pid"
wait "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
echo 'PASS protected gateway read/list/update, forged and missing credentials, tenant scope, verifier outage and SIGTERM cleanup'
