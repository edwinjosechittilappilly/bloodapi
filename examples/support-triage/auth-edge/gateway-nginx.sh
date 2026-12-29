#!/bin/sh
set -eu

if [ "$#" -ne 3 ]; then
    printf 'Usage: sh %s SOCKET PORT DECISION_URL\n' "${0##*/}" >&2
    exit 2
fi
socket=$1
port=$2
decision=$3
cat <<EOF
pid nginx.pid;
error_log error.log warn;
worker_processes 1;
events { worker_connections 32; }
http {
    log_format safe '\$status \$upstream_status \$request_id';
    access_log access.log safe;
    client_body_temp_path client_body;
    proxy_temp_path proxy;
    fastcgi_temp_path fastcgi;
    uwsgi_temp_path uwsgi;
    scgi_temp_path scgi;
    map \$verified_subject \$ticket_location {
        default @verification_unavailable;
        "~^[A-Za-z0-9][A-Za-z0-9._-]{0,255}\$" @verified_ticket;
    }
    server {
        listen 127.0.0.1:$port;
        server_name bloodapi.test;
        add_header X-Request-Id \$request_id always;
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
            proxy_set_header X-Forwarded-Method GET;
            proxy_connect_timeout 250ms;
            proxy_send_timeout 350ms;
            proxy_read_timeout 700ms;
            proxy_next_upstream off;
            proxy_pass $decision;
        }
        location @invalid_credentials {
            default_type application/problem+json;
            add_header X-Request-Id \$request_id always;
            add_header WWW-Authenticate 'Bearer realm="bloodapi"' always;
            add_header Cache-Control no-store always;
            return 401 '{"type":"urn:bloodapi:problem:invalid-credentials","title":"Unauthorized","status":401,"requestId":"\$request_id"}';
        }
        location @verification_unavailable {
            default_type application/problem+json;
            add_header X-Request-Id \$request_id always;
            add_header Cache-Control no-store always;
            return 503 '{"type":"urn:bloodapi:problem:verification-unavailable","title":"Service Unavailable","status":503,"requestId":"\$request_id"}';
        }
        location = /health/live {
            proxy_pass_request_headers off;
            proxy_pass "http://unix:$socket:";
        }
        location /tickets/ {
            if (\$request_method != GET) { return 405; }
            auth_request /_bloodapi_auth;
            auth_request_set \$verified_subject \$upstream_http_x_bloodapi_subject;
            error_page 401 403 = @invalid_credentials;
            error_page 500 = @verification_unavailable;
            # try_files chooses the location after the auth_request access phase.
            try_files "" \$ticket_location;
        }
        location @verified_ticket {
            proxy_pass_request_headers off;
            proxy_set_header X-BloodAPI-Subject \$verified_subject;
            proxy_set_header X-Request-Id \$request_id;
            proxy_intercept_errors off;
            proxy_pass "http://unix:$socket:";
        }
        location / { return 404; }
    }
}
EOF
