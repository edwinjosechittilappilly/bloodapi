# Sourced by replay.sh. All credential responses stay under its private work dir.
make_credential() {
    local subject=$1 output=$2 secret response token
    secret=fixture-$(openssl rand -hex 24)
    response=$work/oauth-$subject.json
    curl --noproxy '*' -s --fail --max-time 10 -H 'Content-Type: application/json' \
        -d "{\"client_id\":\"$subject\",\"client_secret\":\"$secret\",\"grant_types\":[\"client_credentials\"],\"response_types\":[\"token\"],\"scope\":\"tickets:read\",\"audience\":[\"tickets\"],\"token_endpoint_auth_method\":\"client_secret_basic\"}" \
        "$issuer_admin/admin/clients" > "$response" || { echo 'OAuth client registration failed' >&2; return 1; }
    curl --noproxy '*' -s --fail --max-time 10 -X PUT -H 'Content-Type: application/json' \
        -d '{"client_credentials_grant_access_token_lifespan":"1h"}' \
        "$issuer_admin/admin/clients/$subject/lifespans" > "$response" || { echo 'OAuth client lifetime configuration failed' >&2; return 1; }
    curl --noproxy '*' -s --fail --max-time 10 -u "$subject:$secret" \
        -d 'grant_type=client_credentials&scope=tickets%3Aread&audience=tickets' \
        "$issuer_api/oauth2/token" > "$response" || { echo 'OAuth token request failed' >&2; return 1; }
    token=$(jq -er '.access_token | select(type == "string" and test("^[A-Za-z0-9._~-]+$"))' "$response") || { echo 'OAuth token response invalid' >&2; return 1; }
    printf 'header="Authorization: Bearer %s"\n' "$token" > "$output"
    rm -f "$response"
}

start_catalog_clock() {
    local sample
    sample=$(boot_now)
    case $sample in ''|*[!0-9]*) echo 'CLOCK_BOOTTIME unavailable' >&2; return 1;; esac
    [ "$(pg -c "SET ROLE catalog_supervisor; SELECT catalog.cache_configure('$catalog_epoch',$sample,2000000000)")" = configured ]
    (
        while :; do
            sample=$(boot_now) || exit 1
            case $sample in ''|*[!0-9]*) exit 1;; esac
            [ "$(pg -c "SET ROLE catalog_supervisor; SELECT catalog.cache_heartbeat('$catalog_epoch',$sample,2000000000)")" = renewed ] || exit 1
            sleep .2
        done
    ) >"$work/heartbeat.log" 2>&1 & heartbeat_pid=$!
}

catalog_stop() {
    local path=$1
    timeout 8 "$engine" exec --user "$uid:$gid" "$pg_cid" sh -eu -c '
        pid=$(cat "$1/app.pid")
        kill -TERM "$pid"
        tail --pid="$pid" -f /dev/null
        rm -f "$1/app.sock"
    ' _ "$path"
}

catalog_start() {
    local replica=$1 port=$2 path barrier= attempt
    case $replica in
        a) path=$dir_a; barrier=$witness ;;
        b) path=$dir_b ;;
        *) return 1 ;;
    esac
    case $port in ''|*[!0-9]*) echo 'Invalid database port' >&2; return 1;; esac
    [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
    "$engine" exec -d --user "$uid:$gid" -e "BLOODAPI_CATALOG_EPOCH=$catalog_epoch" -e "BLOODAPI_CATALOG_PRIMARY=$catalog_primary" -e "BLOODAPI_CATALOG_WITNESS=$barrier" "$pg_cid" \
        sh -c 'echo $$ > "$1/app.pid"; exec /tmp/catalog-app serve "$1" "$2" "$3" >> "$1/app.log" 2>&1' _ "$path" "$issuer_url" "$port"
    for attempt in $(seq 1 100); do
        [ -S "$path/app.sock" ] && return 0
        sleep .1
    done
    printf 'Replica %s did not start\n' "$replica" >&2; return 1
}

catalog_restart() {
    case $1 in a) catalog_stop "$dir_a";; b) catalog_stop "$dir_b";; *) return 1;; esac
    catalog_start "$@"
}

pg_wait_final() {
    local attempt
    # The temporary initializer accepts socket requests but has no TCP listener.
    for attempt in $(seq 1 100); do
        if timeout 2 "$engine" exec "$pg_cid" pg_isready -h 127.0.0.1 -p 5432 -U catalog_app -d postgres -t 1 >/dev/null 2>&1 &&
            pg -c 'SELECT 1' >/dev/null 2>&1; then return 0; fi
        sleep .1
    done
    echo 'PostgreSQL final listener did not start' >&2; return 1
}

start_gateway() {
    local name=$1 socket=$2 port prefix pid attempt
    port=$("$work/listener" free-port 2>&1)
    prefix=$work/nginx-$name
    mkdir "$prefix"
    sh "$here/edge/gateway-nginx.sh" "$socket" "$port" "$decision_url" > "$prefix/nginx.conf"
    "$nginx" -p "$prefix/" -c "$prefix/nginx.conf" -g 'daemon off;' > "$prefix/console.log" 2>&1 & pid=$!
    case $name in a) port_a=$port; proxy_a=$pid;; b) port_b=$port; proxy_b=$pid;; esac
    for attempt in $(seq 1 100); do
        if lsof -nP -a -p "$pid" -iTCP@127.0.0.1:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then return 0; fi
        if ! kill -0 "$pid" 2>/dev/null; then echo 'nginx exited during startup' >&2; return 1; fi
        sleep .1
    done
    echo 'nginx did not listen' >&2; return 1
}
