#!/bin/sh
set +x
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
edge=$here/../support-triage/auth-edge
engine=${CONTAINER_ENGINE:-docker}
blood=${BLOOD:-$(command -v blood || :)}
nginx_deb=${DESK_NGINX_DEB:?Set DESK_NGINX_DEB to the pinned auth-edge nginx package}
bff=${DESK_BFF_BIN:-}
app_port=${DESK_APP_PORT:-4310}
public_port=${DESK_HYDRA_PUBLIC_PORT:-4311}
gateway_port=${DESK_GATEWAY_PORT:-4312}
admin_port=${DESK_ADMIN_PORT:-4313}
decision_port=${DESK_DECISION_PORT:-4314}
case $blood in /*) ;; *) echo 'BLOOD must be absolute' >&2; exit 2;; esac
case $bff in ''|/*) ;; *) echo 'DESK_BFF_BIN must be absolute' >&2; exit 2;; esac
case $nginx_deb in /*) ;; *) echo 'DESK_NGINX_DEB must be absolute' >&2; exit 2;; esac
if [ "$(uname -s)" != Linux ] || [ "$(uname -m)" != x86_64 ] || [ "$(id -u)" = 0 ]; then
    echo 'The protected desk requires an unprivileged Linux x86-64 host' >&2; exit 2
fi
for port in "$app_port" "$public_port" "$gateway_port" "$admin_port" "$decision_port"; do
    case $port in ''|*[!0-9]*) echo 'Ports must be decimal integers' >&2; exit 2;; esac
    if [ "$port" -lt 1024 ] || [ "$port" -gt 65535 ]; then echo 'Ports must be between 1024 and 65535' >&2; exit 2; fi
done
ports="$app_port $public_port $gateway_port $admin_port $decision_port"
for port in $ports; do
    matches=0
    for other in $ports; do
        [ "$port" != "$other" ] || matches=$((matches + 1))
    done
    [ "$matches" = 1 ] || { echo 'Fixture ports must be distinct' >&2; exit 2; }
done
for tool in "$blood" "$engine" curl jq openssl dpkg-deb timeout tail; do
    command -v "$tool" >/dev/null || { echo "Missing executable: $tool" >&2; exit 2; }
done
expected=55446abb0bdac0866b0d0d8df09cdee2ebcd575e89b985531329bf19b89615d3
actual=$(openssl dgst -sha256 "$nginx_deb")
[ "${actual##* }" = "$expected" ] || { echo 'Pinned nginx package digest mismatch' >&2; exit 2; }
umask 077
work=$(mktemp -d /tmp/bloodapi-desk.XXXXXXXX)
receiver_pid= gateway_pid= bff_pid= network= hydra= verifier= admin_bridge=
phase=
stage() {
    phase=$1
    printf 'DESK_STAGE %s\n' "$phase"
}
# Only signal a process that is still a direct child of this launcher.
owned_child() {
    [ -r "/proc/$1/status" ] || return 1
    child_parent= child_state=
    while IFS= read -r line; do
        case $line in
            State:*) set -- $line; child_state=$2 ;;
            PPid:*) set -- $line; child_parent=$2 ;;
        esac
    done < "/proc/$1/status"
    [ "$child_parent" = "$$" ] && [ "$child_state" != Z ]
}

cleanup() {
    status=$?
    trap '' HUP INT TERM
    trap - EXIT
    if [ "$status" -ne 0 ] && [ -n "$phase" ]; then printf 'DESK_FAILED %s\n' "$phase" >&2; fi
    stage cleanup
    for pid in "$bff_pid" "$gateway_pid" "$receiver_pid"; do
        [ -z "$pid" ] || ! owned_child "$pid" || kill -TERM "$pid" 2>/dev/null || :
    done
    incomplete=0
    for pid in "$bff_pid" "$gateway_pid" "$receiver_pid"; do
        [ -n "$pid" ] || continue
        if ! timeout 5 tail --pid="$pid" -f /dev/null >/dev/null 2>&1; then
            if owned_child "$pid"; then kill -KILL "$pid" 2>/dev/null || :; fi
            timeout 2 tail --pid="$pid" -f /dev/null >/dev/null 2>&1 || :
        fi
        if owned_child "$pid"; then
            incomplete=1
            echo "Fixture child did not exit: $pid" >&2
        else
            wait "$pid" 2>/dev/null || :
        fi
    done
    if [ -n "$admin_bridge" ] && ! timeout 15 "$engine" rm -f "$admin_bridge" >/dev/null 2>&1; then
        incomplete=1; echo 'Admin bridge cleanup failed' >&2
    fi
    if [ -n "$verifier" ] && ! timeout 15 "$engine" rm -f "$verifier" >/dev/null 2>&1; then
        incomplete=1; echo 'Verifier cleanup failed' >&2
    fi
    if [ -n "$hydra" ] && ! timeout 15 "$engine" rm -f "$hydra" >/dev/null 2>&1; then
        incomplete=1; echo 'Issuer cleanup failed' >&2
    fi
    if [ -n "$network" ] && ! timeout 15 "$engine" network rm "$network" >/dev/null 2>&1; then
        incomplete=1; echo 'Fixture network cleanup failed' >&2
    fi
    if [ "$incomplete" = 0 ] && ! timeout 10 rm -rf "$work"; then incomplete=1; fi
    if [ "$incomplete" = 0 ]; then
        printf 'DESK_CLEANUP ok\n'
    else
        printf 'DESK_CLEANUP failed\n' >&2
        [ "$status" -ne 0 ] || status=1
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'trap "" HUP INT TERM; exit 1' HUP INT TERM

# A fresh consumer can initialize its compiler store; dependency resolution stays frozen.
stage build-receiver
(cd "$here/receiver" && "$blood" --frozen build protected_listener.main -o "$work/receiver")
stage build-bff
if [ -z "$bff" ]; then
    (cd "$here" && "$blood" --frozen build protected_ticket_desk.main -o "$work/bff")
    bff=$work/bff
elif [ ! -x "$bff" ]; then
    echo 'DESK_BFF_BIN is not executable' >&2; exit 2
fi
stage nginx
dpkg-deb -x "$nginx_deb" "$work/nginx-root"
nginx=$work/nginx-root/usr/sbin/nginx
"$nginx" -V 2>&1 | grep -q -- --with-http_auth_request_module || { echo 'Pinned nginx lacks auth_request' >&2; exit 2; }
stage receiver
"$work/receiver" "http://127.0.0.1:$public_port/" >"$work/receiver.log" 2>&1 & receiver_pid=$!
n=0
until grep -q '^UNIX /.*\/app.sock$' "$work/receiver.log"; do
    kill -0 "$receiver_pid" 2>/dev/null || { echo 'Receiver failed to start' >&2; exit 1; }
    n=$((n + 1)); [ "$n" -lt 100 ] || { echo 'Receiver startup timed out' >&2; exit 1; }
    sleep .1
done
socket=$(sed -n 's/^UNIX //p' "$work/receiver.log")
[ -S "$socket" ] || { echo 'Receiver socket unavailable' >&2; exit 1; }

DESK_ORIGIN=http://127.0.0.1:$app_port
DESK_HYDRA_PUBLIC=http://127.0.0.1:$public_port
DESK_HYDRA_ADMIN=http://127.0.0.1:$admin_port
DESK_GATEWAY=http://127.0.0.1:$gateway_port
DESK_CLIENT_ID=protected-ticket-desk
DESK_CLIENT_SECRET=$(openssl rand -hex 32)
printf '%s' "$DESK_CLIENT_SECRET" > "$work/client-secret"
DESK_FIXTURE_PASSWORD=$(openssl rand -hex 16)
DESK_ADMIN_SECRET_FILE=$work/admin-secret
admin_secret=$(openssl rand -hex 32)
printf '%s' "$admin_secret" > "$DESK_ADMIN_SECRET_FILE"
DESK_WEB_ROOT=$here/web
export DESK_ORIGIN DESK_HYDRA_PUBLIC DESK_HYDRA_ADMIN DESK_GATEWAY DESK_CLIENT_ID DESK_CLIENT_SECRET DESK_FIXTURE_PASSWORD DESK_ADMIN_SECRET_FILE DESK_WEB_ROOT

printf 'SECRETS_SYSTEM=%s\n' "$(openssl rand -hex 32)" > "$work/hydra.env"
stage hydra
network=$("$engine" network create "protected-desk-$(basename "$work")-$$")
hydra=$("$engine" run -d --pull=never --network "$network" --network-alias hydra \
    -p "127.0.0.1:$public_port:4444" -p "127.0.0.1:$admin_port:4460" -p "127.0.0.1:$decision_port:4456" \
    -e DSN=memory -e SERVE_ADMIN_HOST=127.0.0.1 -e URLS_SELF_ISSUER="$DESK_HYDRA_PUBLIC/" -e URLS_SELF_PUBLIC="$DESK_HYDRA_PUBLIC/" \
    -e URLS_LOGIN="$DESK_ORIGIN/fixture-login" -e URLS_CONSENT="$DESK_ORIGIN/fixture-consent" \
    --env-file "$work/hydra.env" -e LOG_LEVEL=error \
    docker.io/oryd/hydra@sha256:ff67c7fb5f95074fa53374d41151713554960504b340cd3f95b09e65deaea2a9 serve all --dev)
hydra_ip=$("$engine" inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$hydra")
case $hydra_ip in ''|*[!0-9.]*) echo 'Cannot resolve private Hydra address' >&2; exit 1;; esac
n=0
until curl --noproxy '*' -fsS --max-time 1 "$DESK_HYDRA_PUBLIC/.well-known/openid-configuration" >/dev/null 2>&1; do
    n=$((n + 1)); [ "$n" -lt 100 ] || { echo 'Hydra startup timed out' >&2; exit 1; }; sleep .1
done
# The raw administrative listener must never accept container-address traffic.
stage admin-boundary
if curl --noproxy '*' -sS --max-time 1 -o /dev/null "http://$hydra_ip:4445/health/ready" 2>/dev/null; then
    echo 'Raw issuer admin is reachable outside its network namespace' >&2; exit 1
fi

# The bridge shares Hydra's network namespace. Its only bootstrap operation is
# protected by a separate capability, removed immediately after registration.
bootstrap_secret=$(openssl rand -hex 32)
printf 'X-Desk-Bootstrap-Secret: %s\n' "$bootstrap_secret" > "$work/bootstrap.header"
write_admin_config() {
    include_bootstrap=$1
    cat > "$work/admin.conf" <<EOF
pid /tmp/desk-admin.pid;
error_log /dev/stderr warn;
worker_processes 1;
events { worker_connections 16; }
http {
    access_log off;
    server {
        listen 0.0.0.0:4460;
EOF
    for route in 'GET /admin/oauth2/auth/requests/login' 'PUT /admin/oauth2/auth/requests/login/accept' 'GET /admin/oauth2/auth/requests/consent' 'PUT /admin/oauth2/auth/requests/consent/accept'; do
        method=${route%% *}
        path=${route#* }
        cat >> "$work/admin.conf" <<EOF
        location = $path {
            if (\$request_method != $method) { return 405; }
            if (\$http_x_desk_admin_secret != "$admin_secret") { return 403; }
            proxy_set_header X-Desk-Admin-Secret "";
            proxy_pass http://127.0.0.1:4445;
        }
EOF
    done
    if [ "$include_bootstrap" = 1 ]; then
        cat >> "$work/admin.conf" <<EOF
        location = /admin/clients {
            if (\$request_method != POST) { return 405; }
            if (\$http_x_desk_bootstrap_secret != "$bootstrap_secret") { return 403; }
            proxy_set_header X-Desk-Bootstrap-Secret "";
            proxy_pass http://127.0.0.1:4445;
        }
EOF
    fi
    cat >> "$work/admin.conf" <<'EOF'
        location / { return 404; }
    }
}
EOF
}
stage admin-bridge
write_admin_config 1
admin_bridge=$("$engine" create --pull=never --network "container:$hydra" --entrypoint nginx \
    docker.io/library/nginx@sha256:09369da6b10306312cd908661320086bf87fbae1b6b0c49a1f50ba531fef2eab \
    -c /tmp/admin.conf -g 'daemon off;')
"$engine" cp "$work/admin.conf" "$admin_bridge:/tmp/admin.conf"
"$engine" start "$admin_bridge" >/dev/null
n=0
until [ "$(curl --noproxy '*' -sS --max-time 1 -o /dev/null -w '%{http_code}' "$DESK_HYDRA_ADMIN/admin/clients" 2>/dev/null || :)" = 405 ]; do
    n=$((n + 1)); [ "$n" -lt 100 ] || { echo 'Admin bridge startup timed out' >&2; exit 1; }; sleep .1
done
stage client-registration
jq -n --arg id "$DESK_CLIENT_ID" --rawfile secret "$work/client-secret" --arg callback "$DESK_ORIGIN/oauth/callback" \
    '{client_id:$id,client_secret:$secret,grant_types:["authorization_code"],response_types:["code"],scope:"tickets:read",audience:["tickets"],redirect_uris:[$callback],token_endpoint_auth_method:"client_secret_basic"}' > "$work/client.json"
curl --noproxy '*' -fsS --max-time 5 -H "@$work/bootstrap.header" -H 'Content-Type: application/json' --data-binary "@$work/client.json" "$DESK_HYDRA_ADMIN/admin/clients" > /dev/null
write_admin_config 0
"$engine" cp "$work/admin.conf" "$admin_bridge:/tmp/admin.conf"
"$engine" exec "$admin_bridge" nginx -c /tmp/admin.conf -s reload >/dev/null 2>&1
n=0
until [ "$(curl --noproxy '*' -sS --max-time 1 -o /dev/null -w '%{http_code}' "$DESK_HYDRA_ADMIN/admin/clients" 2>/dev/null || :)" = 404 ]; do
    n=$((n + 1)); [ "$n" -lt 100 ] || { echo 'Admin bootstrap closure timed out' >&2; exit 1; }; sleep .1
done
rm -f "$work/bootstrap.header" "$work/client.json" "$work/client-secret"
unset bootstrap_secret

cat > "$work/oathkeeper.yml" <<EOF
log:
  level: error
serve:
  api:
    port: 4456
access_rules:
  repositories:
    - file:///tmp/rules.json
  matching_strategy: regexp
authenticators:
  oauth2_introspection:
    enabled: true
    config:
      introspection_url: http://127.0.0.1:4445/admin/oauth2/introspect
      token_from:
        header: Authorization
      trusted_issuers:
        - $DESK_HYDRA_PUBLIC/
      target_audience:
        - tickets
      required_scope:
        - tickets:read
      scope_strategy: exact
      cache:
        enabled: false
      retry:
        give_up_after: 1s
authorizers:
  allow:
    enabled: true
mutators:
  noop:
    enabled: true
  header:
    enabled: true
    config:
      headers:
        X-BloodAPI-Subject: '{{ .Subject }}'
errors:
  handlers:
    json:
      enabled: true
EOF
{
    printf '[\n'; separator=
    for rule in 'GET tenants/<[^/]+>/tickets/42' 'GET tenants/<[^/]+>/usage/self' 'GET tenants/ready' 'POST decisions/ticket-routing/evaluate'; do
        method=${rule%% *}; path=${rule#* }
        printf '%s\n' "$separator"
        cat <<EOF
{"id":"desk-$method-$path","upstream":{"url":"http://127.0.0.1"},"match":{"url":"http://bloodapi.test/$path","methods":["$method"]},"authenticators":[{"handler":"oauth2_introspection"}],"authorizer":{"handler":"allow"},"mutators":[{"handler":"header","config":{"headers":{"X-BloodAPI-Subject":"{{ .Subject }}","X-BloodAPI-Decision-Method":"$method"}}}]}
EOF
        separator=,
    done
    printf ']\n'
} > "$work/rules.json"
stage verifier
verifier=$("$engine" create --pull=never --network "container:$hydra" \
    docker.io/oryd/oathkeeper@sha256:467329abde34feefca217b7af76fff59e77fe1795a19376e9d479f33c7c198fc serve --config /tmp/config.yml)
chmod 644 "$work/oathkeeper.yml" "$work/rules.json"
"$engine" cp "$work/oathkeeper.yml" "$verifier:/tmp/config.yml"
"$engine" cp "$work/rules.json" "$verifier:/tmp/rules.json"
"$engine" start "$verifier" >/dev/null
stage gateway
BLOODAPI_PROTECTED_CORE=1 sh "$edge/protected-gateway-nginx.sh" "$socket" "$gateway_port" "http://127.0.0.1:$decision_port/decisions" > "$work/gateway.conf"
"$nginx" -p "$work/" -c "$work/gateway.conf" -g 'daemon off;' > "$work/gateway.log" 2>&1 & gateway_pid=$!

stage bff
(cd "$here" && exec "$bff") > "$work/bff.log" 2>&1 & bff_pid=$!
n=0
until [ "$(curl --noproxy '*' -sS --max-time 1 -o /dev/null -w '%{http_code}' "$DESK_ORIGIN/api/session" 2>/dev/null || :)" = 401 ]; do
    for pid in "$receiver_pid" "$gateway_pid" "$bff_pid"; do
        kill -0 "$pid" 2>/dev/null || { echo 'A fixture process exited during startup' >&2; exit 1; }
    done
    n=$((n + 1)); [ "$n" -lt 100 ] || { echo 'Desk startup timed out' >&2; exit 1; }; sleep .1
done
n=0
until [ "$(curl --noproxy '*' -sS --max-time 1 -o /dev/null -w '%{http_code}' "$DESK_GATEWAY/health/ready" 2>/dev/null || :)" = 200 ] &&
      [ "$(curl --noproxy '*' -sS --max-time 1 -o /dev/null -w '%{http_code}' "$DESK_HYDRA_ADMIN/admin/oauth2/auth/requests/login" 2>/dev/null || :)" = 403 ]; do
    for pid in "$receiver_pid" "$gateway_pid" "$bff_pid"; do
        kill -0 "$pid" 2>/dev/null || { echo 'A fixture process exited during startup' >&2; exit 1; }
    done
    n=$((n + 1)); [ "$n" -lt 100 ] || { echo 'Gateway startup timed out' >&2; exit 1; }; sleep .1
done
for pid in "$receiver_pid" "$gateway_pid" "$bff_pid"; do
    kill -0 "$pid" 2>/dev/null || { echo 'A fixture process exited during startup' >&2; exit 1; }
done
stage ready
printf 'Protected desk: %s\nFixture password: %s\n' "$DESK_ORIGIN" "$DESK_FIXTURE_PASSWORD"
wait "$bff_pid"
bff_pid=
