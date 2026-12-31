#!/bin/sh
# Generate one isolated loopback gateway per application socket. The caller owns
# the private nginx prefix and socket directory. Use issuer.sh's protected
# tickets mode for the decision endpoint and its method-specific markers.
set -eu

if [ "$#" -ne 3 ]; then
    printf 'Usage: sh %s SOCKET PORT DECISION_URL\n' "${0##*/}" >&2
    exit 2
fi
socket=$1
port=$2
decision=$3
# These values are interpolated into nginx configuration, not shell commands.
# Restrict them to the local fixture transport and prevent configuration injection.
case $socket in
    /*) ;;
    *) echo 'SOCKET must be an absolute Unix socket path' >&2; exit 2 ;;
esac
case $socket in
    *[!A-Za-z0-9/_.-]*) echo 'Invalid SOCKET path' >&2; exit 2 ;;
esac
case $port in
    ''|*[!0-9]*) echo 'Invalid PORT' >&2; exit 2 ;;
esac
if [ "${#port}" -gt 5 ] || [ "$port" -lt 1 ] || [ "$port" -gt 65535 ]; then
    echo 'Invalid PORT' >&2; exit 2
fi
case $decision in
    http://127.0.0.1:*/decisions) decision_port=${decision#http://127.0.0.1:}; decision_port=${decision_port%/decisions} ;;
    *) echo 'DECISION_URL must be http://127.0.0.1:PORT/decisions' >&2; exit 2 ;;
esac
case $decision_port in
    ''|*[!0-9]*) echo 'Invalid DECISION_URL port' >&2; exit 2 ;;
esac
if [ "${#decision_port}" -gt 5 ] || [ "$decision_port" -lt 1 ] || [ "$decision_port" -gt 65535 ]; then
    echo 'Invalid DECISION_URL port' >&2; exit 2
fi

cat <<EOF
pid nginx.pid;
error_log error.log warn;
worker_processes 1;
events { worker_connections 64; }
http {
    log_format safe '\$status \$upstream_status \$request_id';
    access_log access.log safe;
    client_body_temp_path client_body;
    proxy_temp_path proxy;
    fastcgi_temp_path fastcgi;
    uwsgi_temp_path uwsgi;
    scgi_temp_path scgi;

    # Match the raw target, not nginx's decoded or normalized URI. Queries,
    # escapes, repeated slashes and noncanonical selectors never reach auth/app.
    map "\$request_method:\$request_uri" \$route_valid {
        default 0;
        "~^GET:/tenants/[A-Za-z0-9][A-Za-z0-9._-]{0,63}/queues$" 1;
        "~^(GET|PUT|DELETE):/tenants/[A-Za-z0-9][A-Za-z0-9._-]{0,63}/queues/[A-Za-z0-9][A-Za-z0-9._-]{0,63}$" 1;
    }
    map "\$request_method:\$verified_method:\$verified_subject" \$verified_target {
        default @verification_unavailable;
        "~^GET:GET:[A-Za-z0-9][A-Za-z0-9._-]{0,255}$" @verified_get;
        "~^PUT:PUT:[A-Za-z0-9][A-Za-z0-9._-]{0,255}$" @verified_write;
        "~^DELETE:DELETE:[A-Za-z0-9][A-Za-z0-9._-]{0,255}$" @verified_write;
    }
    server {
        listen 127.0.0.1:$port;
        server_name bloodapi.test;
        add_header X-Request-Id \$request_id always;
        add_header Cache-Control no-store always;
        proxy_hide_header X-Request-Id;
        proxy_hide_header Cache-Control;
        proxy_hide_header ETag;
        proxy_hide_header Last-Modified;
        proxy_cache off;
        proxy_next_upstream off;
        proxy_connect_timeout 10s;
        proxy_send_timeout 10s;
        proxy_read_timeout 10s;

        location = /_bloodapi_auth {
            internal;
            proxy_method GET;
            proxy_pass_request_body off;
            proxy_pass_request_headers off;
            proxy_set_header Content-Length "";
            proxy_set_header Authorization \$http_authorization;
            proxy_set_header X-Forwarded-Proto http;
            proxy_set_header X-Forwarded-Host bloodapi.test;
            proxy_set_header X-Forwarded-Uri \$request_uri;
            proxy_set_header X-Forwarded-Method \$bloodapi_method;
            proxy_pass $decision;
        }
        location @invalid_credentials {
            default_type application/problem+json;
            add_header X-Request-Id \$request_id always;
            add_header Cache-Control no-store always;
            add_header WWW-Authenticate 'Bearer realm="bloodapi"' always;
            return 401 '{"type":"urn:bloodapi:problem:invalid-credentials","title":"Unauthorized","status":401,"requestId":"\$request_id"}';
        }
        location @verification_unavailable {
            default_type application/problem+json;
            return 503 '{"type":"urn:bloodapi:problem:verification-unavailable","title":"Service Unavailable","status":503,"requestId":"\$request_id"}';
        }
        location @upstream_unavailable {
            default_type application/problem+json;
            return 503 '{"type":"urn:bloodapi:problem:unavailable","title":"Service Unavailable","status":503,"requestId":"\$request_id"}';
        }
        location / {
            if (\$route_valid = 0) { return 404; }
            set \$bloodapi_method \$request_method;
            auth_request /_bloodapi_auth;
            auth_request_set \$verified_subject \$upstream_http_x_bloodapi_subject;
            auth_request_set \$verified_method \$upstream_http_x_bloodapi_decision_method;
            error_page 401 403 = @invalid_credentials;
            error_page 500 = @verification_unavailable;
            try_files "" \$verified_target;
        }
EOF

# Header allowlisting drops every caller identity, credential and validator,
# including duplicate and alternate spellings. Only writes carry a body.
for target in get write; do
    cat <<EOF
        location @verified_$target {
            error_page 502 504 = @upstream_unavailable;
            proxy_intercept_errors on;
            proxy_pass_request_headers off;
            proxy_set_header X-BloodAPI-Subject \$verified_subject;
            proxy_set_header X-Request-Id \$request_id;
EOF
    if [ "$target" = get ]; then
        cat <<'EOF'
            proxy_pass_request_body off;
            proxy_set_header Content-Length "";
EOF
    else
        cat <<'EOF'
            proxy_set_header Content-Type $http_content_type;
EOF
    fi
    cat <<EOF
            proxy_pass "http://unix:$socket:";
        }
EOF
done
cat <<'EOF'
    }
}
EOF
