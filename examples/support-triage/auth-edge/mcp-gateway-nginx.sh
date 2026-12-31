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
    map "\$bloodapi_method:\$verified_method:\$verified_subject" \$mcp_location {
        default @verification_unavailable;
        "~^POST:POST:[A-Za-z0-9][A-Za-z0-9._-]{0,255}\$" @verified_mcp;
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
            proxy_set_header X-Forwarded-Method \$bloodapi_method;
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
        location = /mcp {
            if (\$request_uri != /mcp) { return 404; }
            if (\$request_method != POST) { return 405; }
            set \$bloodapi_method \$request_method;
            auth_request /_bloodapi_auth;
            auth_request_set \$verified_subject \$upstream_http_x_bloodapi_subject;
            auth_request_set \$verified_method \$upstream_http_x_bloodapi_decision_method;
            error_page 401 403 = @invalid_credentials;
            error_page 500 = @verification_unavailable;
            try_files "" \$mcp_location;
        }
        location @verified_mcp {
            # Pass untouched protocol fields so empty and duplicate fields reach
            # native validation. None of these fields establishes identity.
            proxy_pass_request_headers on;
            proxy_set_header X-BloodAPI-Subject \$verified_subject;
            proxy_set_header X-Request-Id \$request_id;
            proxy_set_header Authorization "";
            proxy_set_header Proxy-Authorization "";
            proxy_set_header Cookie "";
            proxy_set_header X_BloodAPI_Subject "";
            proxy_set_header X-BloodAPI-Issuer "";
            proxy_set_header X-BloodAPI-Decision-Method "";
            proxy_set_header X-Forwarded-User "";
            proxy_set_header X-Forwarded-For "";
            proxy_set_header X-Forwarded-Host "";
            proxy_set_header X-Forwarded-Proto "";
            proxy_set_header X-Forwarded-Port "";
            proxy_set_header X-Forwarded-Prefix "";
            proxy_set_header X-Forwarded-Uri "";
            proxy_set_header X-Forwarded-Method "";
            proxy_set_header X-Forwarded-Server "";
            proxy_set_header X-Forwarded-Ssl "";
            proxy_set_header X-Forwarded-Scheme "";
            proxy_set_header X-Forwarded-Client-Cert "";
            proxy_set_header Forwarded "";
            proxy_set_header X-Real-IP "";
            proxy_set_header X-Remote-User "";
            proxy_set_header Remote-User "";
            proxy_set_header X-Auth-Request-User "";
            proxy_set_header X-Authenticated-User "";
            proxy_set_header X-Original-User "";
            proxy_set_header X-Original-Uri "";
            proxy_set_header X-Original-Url "";
            proxy_set_header X-Tenant-ID "";
            proxy_hide_header X-Request-Id;
            proxy_next_upstream off;
            proxy_intercept_errors off;
            proxy_pass "http://unix:$socket:";
        }
        location / { return 404; }
    }
}
EOF
