# Sourced by the qualification driver; no commands run at source time.
# Hydra v26.2.0 APIs: https://www.ory.com/docs/hydra/reference/api
# Login/consent: https://www.ory.com/docs/oauth2-oidc/custom-login-consent/flow
# Per-grant lifetimes: https://www.ory.com/docs/hydra/guides/client-token-expiration

tokens_replay() (
    set +x
    set -eu
    umask 077

    # Fixture-only confidential clients; these are not deployment credentials.
    client=fixture-agent
    secret=fixture-agent-secret-only-for-local-replay
    wrong_client=fixture-wrong-audience
    wrong_secret=fixture-wrong-audience-secret-only-for-local-replay
    callback=http://127.0.0.1/fixture-callback
    verifier=fixture-pkce-verifier-0123456789-abcdefghijklmnopqrstuvwxyz-0123456789
    challenge=$(printf %s "$verifier" | openssl dgst -sha256 -binary | openssl base64 -A | tr '+/' '-_' | tr -d '=')
    headers=$work/token-headers
    body=$work/token-body
    cookies=$work/token-cookies
    ttl=${TOKEN_ACCESS_TTL_SECONDS:-10}
    case $ttl in ''|*[!0-9]*|0) echo 'invalid TOKEN_ACCESS_TTL_SECONDS' >&2; return 1;; esac
    if [ "$ttl" -gt 60 ]; then echo 'TOKEN_ACCESS_TTL_SECONDS exceeds 60' >&2; return 1; fi

    # Never print response bodies, redirect locations, cookies, or curl diagnostics.
    token_request() {
        status=$(curl --noproxy '*' -s --connect-timeout 3 --max-time 10 -o "$body" -w '%{http_code}' "$@") || {
            echo 'OAuth fixture request failed' >&2; return 1;
        }
    }
    require_status() {
        if [ "$status" != "$1" ]; then
            echo "OAuth fixture: expected HTTP $1, got $status" >&2
            return 1
        fi
    }
    json_value() {
        jq -er "$1 | select(type == \"string\" and length > 0)" "$body" 2>/dev/null || {
            echo 'OAuth fixture: missing response field' >&2; return 1;
        }
    }
    # Extract a single query value from a fixture-issued redirect. Hydra's
    # challenge and code values use URL-safe or percent-encoded characters.
    query_value() {
        value=$(printf '%s\n' "$1" | tr '?&' '\n\n' | sed -n "s/^$2=//p")
        case $value in ''|*[!A-Za-z0-9._~%-]*) echo "OAuth fixture: invalid redirect parameter $2" >&2; return 1;; esac
        printf '%s' "$value"
    }
    location() {
        redirect=$(awk 'BEGIN { IGNORECASE=1 } /^[Ll]ocation:/ { sub(/^[^:]*:[[:space:]]*/, ""); sub(/\r$/, ""); print; exit }' "$headers")
        [ -n "$redirect" ] || { echo 'OAuth fixture: missing redirect' >&2; return 1; }
    }
    public_redirect() {
        case $1 in
            "$issuer_url"*) public_url="$issuer_api/${1#"$issuer_url"}" ;;
            "$issuer_api"/*) public_url=$1 ;;
            *) echo 'OAuth fixture: unexpected issuer redirect' >&2; return 1 ;;
        esac
    }
    follow_public() {
        public_redirect "$1"
        token_request -D "$headers" -b "$cookies" -c "$cookies" "$public_url"
        case $status in 302|303) ;; *) echo "OAuth fixture: expected redirect, got $status" >&2; return 1;; esac
        location
    }
    authorize() {
        rm -f "$cookies"
        token_request -D "$headers" -c "$cookies" -G "$issuer_api/oauth2/auth" \
            --data-urlencode 'response_type=code' --data-urlencode "client_id=$client" \
            --data-urlencode "redirect_uri=$callback" --data-urlencode 'scope=tickets:read offline_access' \
            --data-urlencode 'audience=tickets' --data-urlencode "code_challenge=$challenge" \
            --data-urlencode 'code_challenge_method=S256' --data-urlencode 'state=fixture-state'
        require_status 302
        location
        case $redirect in http://127.0.0.1/fixture-login\?*) ;; *) echo 'OAuth fixture: unexpected login redirect' >&2; return 1;; esac
        login_challenge=$(query_value "$redirect" login_challenge)
        token_request -X PUT -H 'Content-Type: application/json' \
            -d '{"subject":"agent-demo","remember":false}' \
            "$issuer_admin/admin/oauth2/auth/requests/login/accept?login_challenge=$login_challenge"
        require_status 200
        next=$(json_value .redirect_to)
        follow_public "$next"
        case $redirect in http://127.0.0.1/fixture-consent\?*) ;; *) echo 'OAuth fixture: unexpected consent redirect' >&2; return 1;; esac
        consent_challenge=$(query_value "$redirect" consent_challenge)
        token_request -X PUT -H 'Content-Type: application/json' \
            -d '{"grant_scope":["tickets:read","offline_access"],"grant_access_token_audience":["tickets"],"remember":false}' \
            "$issuer_admin/admin/oauth2/auth/requests/consent/accept?consent_challenge=$consent_challenge"
        require_status 200
        next=$(json_value .redirect_to)
        follow_public "$next"
        case $redirect in "$callback"\?*) ;; *) echo 'OAuth fixture: unexpected callback' >&2; return 1;; esac
        [ "$(query_value "$redirect" state)" = fixture-state ] || { echo 'OAuth fixture: state mismatch' >&2; return 1; }
        code=$(query_value "$redirect" code)
        token_request -u "$client:$secret" -X POST "$issuer_api/oauth2/token" \
            --data-urlencode 'grant_type=authorization_code' --data-urlencode "code=$code" \
            --data-urlencode "redirect_uri=$callback" --data-urlencode "code_verifier=$verifier"
        require_status 200
        access=$(json_value .access_token)
        refresh=$(json_value .refresh_token)
    }

    token_request -X POST -H 'Content-Type: application/json' "$issuer_admin/admin/clients" \
        -d '{"client_id":"fixture-agent","client_secret":"fixture-agent-secret-only-for-local-replay","grant_types":["authorization_code","refresh_token"],"response_types":["code"],"redirect_uris":["http://127.0.0.1/fixture-callback"],"scope":"tickets:read offline_access","audience":["tickets"],"token_endpoint_auth_method":"client_secret_basic"}'
    require_status 201
    token_request -X PUT -H 'Content-Type: application/json' "$issuer_admin/admin/clients/$client/lifespans" \
        -d "{\"authorization_code_grant_access_token_lifespan\":\"${ttl}s\",\"refresh_token_grant_access_token_lifespan\":\"5m\"}"
    require_status 200
    token_request -X POST -H 'Content-Type: application/json' "$issuer_admin/admin/clients" \
        -d '{"client_id":"fixture-wrong-audience","client_secret":"fixture-wrong-audience-secret-only-for-local-replay","grant_types":["client_credentials"],"response_types":["token"],"scope":"tickets:read","audience":["not-tickets"],"token_endpoint_auth_method":"client_secret_basic"}'
    require_status 201

    authorize
    original_access=$access
    original_refresh=$refresh
    expect_protected 200 "$original_access"
    expect_protected 401 "$original_refresh"
    token_request -u "$wrong_client:$wrong_secret" -X POST "$issuer_api/oauth2/token" \
        --data-urlencode 'grant_type=client_credentials' --data-urlencode 'scope=tickets:read' --data-urlencode 'audience=not-tickets'
    require_status 200
    wrong_access=$(json_value .access_token)
    expect_protected 401 "$wrong_access"
    echo 'PASS issuer access accepted; refresh token and wrong audience refused'

    # Poll the issuer's real introspection result, not a fabricated clock or token.
    attempts=0
    while :; do
        token_request -X POST "$issuer_admin/admin/oauth2/introspect" --data-urlencode "token=$original_access"
        require_status 200
        active=$(jq -er '.active | if type == "boolean" then tostring else error("invalid active") end' "$body" 2>/dev/null) || {
            echo 'OAuth fixture: invalid introspection response' >&2; return 1;
        }
        [ "$active" = false ] && break
        attempts=$((attempts + 1))
        if [ "$attempts" -ge $((ttl + 10)) ]; then echo 'OAuth fixture: access token did not expire' >&2; return 1; fi
        sleep 1
    done
    expect_protected 401 "$original_access"
    token_request -u "$client:$secret" -X POST "$issuer_api/oauth2/token" \
        --data-urlencode 'grant_type=refresh_token' --data-urlencode "refresh_token=$original_refresh"
    require_status 200
    renewed_access=$(json_value .access_token)
    renewed_refresh=$(json_value .refresh_token)
    [ "$renewed_refresh" != "$original_refresh" ] || { echo 'OAuth fixture: refresh token was not rotated' >&2; return 1; }
    expect_protected 200 "$renewed_access"
    echo 'PASS expired access refused; issuer renewed access and rotated refresh'
    expect_verification_faults "$renewed_access"
    token_request -u "$client:$secret" -X POST "$issuer_api/oauth2/token" \
        --data-urlencode 'grant_type=refresh_token' --data-urlencode "refresh_token=$original_refresh"
    require_status 400
    [ "$(json_value .error)" = invalid_grant ] || { echo 'OAuth fixture: refresh reuse was not rejected as invalid_grant' >&2; return 1; }

    # Reuse detection can revoke the entire first grant. Give the independent
    # revocation control a long lifetime so expiry cannot explain the denial.
    token_request -X PUT -H 'Content-Type: application/json' "$issuer_admin/admin/clients/$client/lifespans" \
        -d '{"authorization_code_grant_access_token_lifespan":"5m","refresh_token_grant_access_token_lifespan":"5m"}'
    require_status 200
    authorize
    expect_protected 200 "$access"
    token_request -X POST "$issuer_admin/admin/oauth2/introspect" --data-urlencode "token=$access"
    require_status 200
    revocation_exp=$(jq -er 'select(.active == true) | .exp | select(type == "number" and . == floor and . > 0)' "$body" 2>/dev/null) || {
        echo 'OAuth fixture: revocation control is not active with an expiration' >&2; return 1;
    }
    if [ "$(date +%s)" -ge "$revocation_exp" ]; then
        echo 'OAuth fixture: revocation control already expired' >&2; return 1
    fi
    token_request -u "$client:$secret" -X POST "$issuer_api/oauth2/revoke" \
        --data-urlencode "token=$access" --data-urlencode 'token_type_hint=access_token'
    require_status 200
    expect_protected 401 "$access"
    if [ "$(date +%s)" -ge "$revocation_exp" ]; then
        echo 'OAuth fixture: revocation control expired before denial' >&2; return 1
    fi
    echo 'PASS rotated refresh reuse refused; revocation took effect on the next request'
)
