# Sourced by the qualification fixture; no containers are started at source time.
# Only public fixture configuration belongs in these files; $work remains private.
issuer_copy() {
    chmod 0644 "$1" || return 1
    "$issuer_engine" cp "$1" "$issuer_verifier:$2"
}

issuer_check_running() {
    issuer_state=$(timeout 5 "$issuer_engine" inspect --format '{{.State.Running}} {{.State.ExitCode}}' "$1" 2>/dev/null) || {
        printf 'Cannot inspect owned container %s\n' "$1" >&2
        return 1
    }
    case "$issuer_state" in
        'true '*) return 0 ;;
        *)
            printf 'Owned container %s is not running (state: %s)\n' "$1" "$issuer_state" >&2
            return 1 ;;
    esac
}

issuer_decision_ready() {
    issuer_health=$(curl --noproxy '*' -s --max-time .7 -o /dev/null -w '%{http_code}' \
        -H 'Authorization: Bearer invalid-synthetic-token' \
        -H 'X-Forwarded-Proto: http' -H 'X-Forwarded-Host: bloodapi.test' \
        -H "X-Forwarded-Uri: ${issuer_probe_path:-/tickets/42}" -H 'X-Forwarded-Method: GET' \
        "$decision_url") || return 1
    [ "$issuer_health" = 401 ]
}

issuer_start() {
    issuer_engine=${CONTAINER_ENGINE:-docker}
    issuer_url='http://hydra:4444/'
    issuer_audience=tickets
    issuer_scope='tickets:read'
    issuer_network=
    issuer_hydra=
    issuer_verifier=

    cat > "$work/oathkeeper.yml" <<'EOF'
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
      introspection_url: http://hydra:4445/admin/oauth2/introspect
      token_from:
        header: Authorization
      trusted_issuers:
        - http://hydra:4444/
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
    cat > "$work/rules.json" <<'EOF'
[
  {
    "id": "tickets-read",
    "upstream": {"url": "http://127.0.0.1"},
    "match": {"url": "http://bloodapi.test/tickets/<[0-9]+>", "methods": ["GET"]},
    "authenticators": [{"handler": "oauth2_introspection"}],
    "authorizer": {"handler": "allow"},
    "mutators": [{"handler": "header"}]
  }
]
EOF
    if [ "${BLOODAPI_PROTECTED_TICKETS:-}" = 1 ]; then
        issuer_probe_path=/tenants/one/tickets/1
        # Each method has an independent decision marker. nginx compares it to
        # the original request method before forwarding to the private listener.
        {
            printf '[\n'
            separator=
            for method in GET POST PUT PATCH DELETE HEAD OPTIONS; do
                printf '%s\n' "$separator"
                cat <<EOF
  {
    "id": "tenant-$method",
    "upstream": {"url": "http://127.0.0.1"},
    "match": {"url": "http://bloodapi.test/tenants/<.*>", "methods": ["$method"]},
    "authenticators": [{"handler": "oauth2_introspection"}],
    "authorizer": {"handler": "allow"},
    "mutators": [{"handler": "header", "config": {"headers": {
      "X-BloodAPI-Subject": "{{ .Subject }}",
      "X-BloodAPI-Decision-Method": "$method"
    }}}]
  }
EOF
                separator=,
            done
            printf ']\n'
        } > "$work/rules.json"
    fi
    if [ "${BLOODAPI_PROTECTED_CORE:-}" = 1 ]; then
        issuer_probe_path=/tenants/acme/usage/self
        {
            printf '[\n'
            separator=
            set -- 'POST decisions/ticket-routing/evaluate' 'POST tenants/<[^/]+>/exports' 'GET tenants/<[^/]+>/usage/self' 'GET tenants/ready'
            if [ "${BLOODAPI_PROTECTED_PROMPTS:-}" = 1 ] || [ "${BLOODAPI_PROTECTED_PROMPT_STREAMS:-}" = 1 ]; then
                set -- "$@" 'POST prompts/ticket-classification'
            fi
            if [ "${BLOODAPI_PROTECTED_PROMPT_STREAMS:-}" = 1 ]; then
                set -- "$@" 'POST prompts/ticket-classification/events'
            fi
            if [ "${BLOODAPI_PROTECTED_STREAMS:-}" = 1 ]; then
                set -- "$@" 'GET tenants/<[^/]+>/exports/<[^/]+>/events'
            fi
            if [ "${BLOODAPI_PROTECTED_CACHE:-}" = 1 ]; then
                set -- "$@" 'GET tenants/<[^/]+>/tickets/<[^/]+>'
            fi
            for rule do
                method=${rule%% *}
                path=${rule#* }
                printf '%s\n' "$separator"
                cat <<EOF
  {
    "id": "core-$method-$path",
    "upstream": {"url": "http://127.0.0.1"},
    "match": {"url": "http://bloodapi.test/$path", "methods": ["$method"]},
    "authenticators": [{"handler": "oauth2_introspection"}],
    "authorizer": {"handler": "allow"},
    "mutators": [{"handler": "header", "config": {"headers": {
      "X-BloodAPI-Subject": "{{ .Subject }}",
      "X-BloodAPI-Decision-Method": "$method"
    }}}]
  }
EOF
                separator=,
            done
            printf ']\n'
        } > "$work/rules.json"
    fi
    if [ "${BLOODAPI_PROTECTED_MCP:-}" = 1 ]; then
        jq '. += [{
          "id": "mcp-post",
          "upstream": {"url": "http://127.0.0.1"},
          "match": {"url": "http://bloodapi.test/mcp", "methods": ["POST"]},
          "authenticators": [{"handler": "oauth2_introspection"}],
          "authorizer": {"handler": "allow"},
          "mutators": [{"handler": "header", "config": {"headers": {
            "X-BloodAPI-Subject": "{{ .Subject }}",
            "X-BloodAPI-Decision-Method": "POST"
          }}}]
        }]' "$work/rules.json" > "$work/rules-mcp.json"
        mv "$work/rules-mcp.json" "$work/rules.json"
    fi
    issuer_network=$("$issuer_engine" network create "auth-edge-$(basename "$work")-$$") || return 1
    issuer_hydra=$("$issuer_engine" run -d --network "$issuer_network" --network-alias hydra \
        -p 127.0.0.1::4444 -p 127.0.0.1::4445 \
        -e DSN=memory -e URLS_SELF_ISSUER="$issuer_url" \
        -e URLS_LOGIN=http://127.0.0.1/fixture-login \
        -e URLS_CONSENT=http://127.0.0.1/fixture-consent \
        -e SECRETS_SYSTEM=fixture-only-synthetic-secret-not-for-production \
        -e LOG_LEVEL=error \
        docker.io/oryd/hydra@sha256:ff67c7fb5f95074fa53374d41151713554960504b340cd3f95b09e65deaea2a9 \
        serve all --dev) || return 1
    issuer_api=http://$("$issuer_engine" port "$issuer_hydra" 4444/tcp | head -n 1)
    issuer_admin=http://$("$issuer_engine" port "$issuer_hydra" 4445/tcp | head -n 1)
    # Docker may allocate a new anonymous published port on restart. The gateway
    # must keep its verifier address when the replay deliberately restarts Oathkeeper.
    issuer_verifier_port=$("$work/listener" free-port 2>&1)
    issuer_verifier=$("$issuer_engine" create --network "$issuer_network" \
        -p "127.0.0.1:$issuer_verifier_port:4456" \
        docker.io/oryd/oathkeeper@sha256:467329abde34feefca217b7af76fff59e77fe1795a19376e9d479f33c7c198fc \
        serve --config /tmp/config.yml) || return 1
    issuer_copy "$work/oathkeeper.yml" /tmp/config.yml || return 1
    issuer_copy "$work/rules.json" /tmp/rules.json || return 1
    "$issuer_engine" start "$issuer_verifier" >/dev/null || return 1
    decision_url=http://$("$issuer_engine" port "$issuer_verifier" 4456/tcp | head -n 1)/decisions
    export issuer_api issuer_admin decision_url issuer_url issuer_audience issuer_scope
    issuer_attempt=0
    until curl --noproxy '*' -fsS --max-time 2 "$issuer_api/.well-known/openid-configuration" >/dev/null 2>&1 && \
          issuer_decision_ready; do
        issuer_check_running "$issuer_hydra" || return 1
        issuer_check_running "$issuer_verifier" || return 1
        issuer_attempt=$((issuer_attempt + 1))
        if [ "$issuer_attempt" -ge 30 ]; then
            echo 'issuer or verifier failed to become ready' >&2
            return 1
        fi
        sleep 1
    done
}

issuer_stop() {
    issuer_cleanup_status=0
    if [ -n "${issuer_verifier:-}" ]; then
        if timeout 15 "$issuer_engine" rm -f "$issuer_verifier" >/dev/null 2>&1; then
            issuer_verifier=
        else
            printf 'Failed to remove owned verifier container %s\n' "$issuer_verifier" >&2
            issuer_cleanup_status=1
        fi
    fi
    if [ -n "${issuer_hydra:-}" ]; then
        if timeout 15 "$issuer_engine" rm -f "$issuer_hydra" >/dev/null 2>&1; then
            issuer_hydra=
        else
            printf 'Failed to remove owned issuer container %s\n' "$issuer_hydra" >&2
            issuer_cleanup_status=1
        fi
    fi
    if [ -n "${issuer_network:-}" ]; then
        if timeout 15 "$issuer_engine" network rm "$issuer_network" >/dev/null 2>&1; then
            issuer_network=
        else
            printf 'Failed to remove owned network %s\n' "$issuer_network" >&2
            issuer_cleanup_status=1
        fi
    fi
    return "$issuer_cleanup_status"
}

issuer_suspend_verifier() {
    timeout 15 "$issuer_engine" stop "$issuer_verifier" >/dev/null
}

issuer_resume_verifier() {
    "$issuer_engine" start "$issuer_verifier" >/dev/null
    mapped=$("$issuer_engine" port "$issuer_verifier" 4456/tcp | head -n 1)
    if [ "$decision_url" != "http://$mapped/decisions" ]; then
        echo 'Verifier changed its published port after restart' >&2
        return 1
    fi
    issuer_attempt=0
    until issuer_decision_ready; do
        issuer_check_running "$issuer_verifier" || return 1
        issuer_attempt=$((issuer_attempt + 1))
        if [ "$issuer_attempt" -ge 30 ]; then
            printf 'Restarted verifier did not become ready (last decision HTTP %s)\n' "${issuer_health:-unknown}" >&2
            return 1
        fi
        sleep 1
    done
}
