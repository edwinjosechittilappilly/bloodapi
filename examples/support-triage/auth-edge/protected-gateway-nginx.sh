#!/bin/sh
set -eu

# Transform the pinned edge; the public fixture remains unchanged.
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$here/gateway-nginx.sh" "$@" | awk '
/    map \$verified_subject \$ticket_location \{/ {
    if (core == "1") {
        print "    map $http_x_tenant_id $selector_valid {"
        print "        default 0;"
        print "        \"~^[A-Za-z0-9][A-Za-z0-9._-]{0,255}$\" 1;"
        print "    }"
    }
    print "    map \"$request_method:$verified_method\" $method_matches {"
    print "        default 0;"
    print "        ~^(GET:GET|POST:POST|PUT:PUT|PATCH:PATCH|DELETE:DELETE|HEAD:HEAD|OPTIONS:OPTIONS)$ 1;"
    print "    }"
    print "    map \"$method_matches:$verified_subject\" $ticket_location {"
    next
}
/        "~\^\[A-Za-z0-9\]/ { sub(/~\^/, "~^1:"); print; next }
/            proxy_set_header X-Forwarded-Method GET;/ {
    print "            proxy_set_header X-Forwarded-Method $bloodapi_method;"; next
}
/        location = \/health\/live \{/ {
    print "        location = /_bloodapi_ready {"
    print "            internal;"
    print "            proxy_method GET;"
    print "            proxy_pass_request_body off;"
    print "            proxy_pass_request_headers off;"
    print "            proxy_set_header Content-Length \"\";"
    print "            proxy_set_header Authorization \"Bearer invalid-synthetic-token\";"
    print "            proxy_set_header X-Forwarded-Proto http;"
    print "            proxy_set_header X-Forwarded-Host bloodapi.test;"
    print "            proxy_set_header X-Forwarded-Uri /tenants/ready;"
    print "            proxy_set_header X-Forwarded-Method GET;"
    print "            proxy_connect_timeout 250ms;"
    print "            proxy_send_timeout 350ms;"
    print "            proxy_read_timeout 700ms;"
    print "            proxy_next_upstream off;"
    print "            proxy_pass " decision ";"
    print "        }"
    print "        location = /health/ready {"
    print "            auth_request /_bloodapi_ready;"
    print "            error_page 401 = @health_ready;"
    print "            error_page 403 500 = @verification_unavailable;"
    print "            try_files \"\" @verification_unavailable;"
    print "        }"
    print "        location @health_ready {"
    print "            proxy_pass_request_headers off;"
    print "            proxy_intercept_errors off;"
    print "            proxy_pass \"http://unix:" socket ":\";"
    print "        }"
    print; next
}
/        location \/tickets\/ \{/ {
    if (core == "1") {
        print "        location = /decisions/ticket-routing/evaluate {"
        print "            if ($request_uri != /decisions/ticket-routing/evaluate) { return 404; }"
        print "            set $bloodapi_method $request_method;"
        print "            auth_request /_bloodapi_auth;"
        print "            auth_request_set $verified_subject $upstream_http_x_bloodapi_subject;"
        print "            auth_request_set $verified_method $upstream_http_x_bloodapi_decision_method;"
        print "            error_page 401 403 = @invalid_credentials;"
        print "            error_page 500 = @verification_unavailable;"
        print "            try_files \"\" $ticket_location;"
        print "        }"
        if (prompts == "1") {
            print "        location = /prompts/ticket-classification {"
            print "            default_type application/problem+json;"
            print "            if ($request_uri != /prompts/ticket-classification) { return 404; }"
            print "            if ($request_method ~ ^(GET|HEAD|PUT|PATCH|DELETE|OPTIONS)$) {"
            print "                add_header X-Request-Id $request_id always;"
            print "                add_header Cache-Control no-store always;"
            print "                add_header Allow POST always;"
            print "                return 405 \047{\"type\":\"urn:bloodapi:problem:method-not-allowed\",\"title\":\"Method Not Allowed\",\"status\":405,\"requestId\":\"$request_id\"}\047;"
            print "            }"
            print "            set $bloodapi_method $request_method;"
            print "            auth_request /_bloodapi_auth;"
            print "            auth_request_set $verified_subject $upstream_http_x_bloodapi_subject;"
            print "            auth_request_set $verified_method $upstream_http_x_bloodapi_decision_method;"
            print "            error_page 401 403 = @invalid_credentials;"
            print "            error_page 500 = @verification_unavailable;"
            print "            try_files \"\" $ticket_location;"
            print "        }"
        }
        print "        location @verified_decision {"
        print "            default_type application/problem+json;"
        print "            if ($selector_valid = 0) {"
        print "                add_header X-Request-Id $request_id always;"
        print "                add_header Cache-Control no-store always;"
        print "                return 422 \047{\"type\":\"urn:bloodapi:problem:invalid-input\",\"title\":\"Unprocessable Content\",\"status\":422,\"requestId\":\"$request_id\",\"errors\":[{\"code\":\"invalid_value\",\"in\":\"header\",\"name\":\"X-Tenant-ID\"}]}\047;"
        print "            }"
        print "            proxy_pass_request_headers off;"
        print "            proxy_set_header X-BloodAPI-Subject $verified_subject;"
        print "            proxy_set_header X-Request-Id $request_id;"
        print "            proxy_set_header X-Tenant-ID $http_x_tenant_id;"
        print "            proxy_set_header Content-Type $http_content_type;"
        print "            proxy_hide_header X-Request-Id;"
        print "            proxy_intercept_errors off;"
        print "            proxy_next_upstream off;"
        print "            proxy_pass \"http://unix:" socket ":\";"
        print "        }"
    }
    print "        location = /tenants { return 404; }"
    print "        location = /tenants/ { return 404; }"
    print "        location /tenants/ {"
    print "            set $bloodapi_method $request_method;"
    next
}
/            if \(\$request_method != GET\) \{ return 405; \}/ { next }
/            auth_request_set \$verified_subject / {
    print
    print "            auth_request_set $verified_method $upstream_http_x_bloodapi_decision_method;"
    next
}
 /        location @verified_ticket \{/ {
    print
    if (core == "1") {
        print "            error_page 418 = @verified_decision;"
        print "            if ($request_uri = /decisions/ticket-routing/evaluate) { return 418; }"
        if (prompts == "1") print "            if ($request_uri = /prompts/ticket-classification) { return 418; }"
    }
    next
 }
/            proxy_set_header X-BloodAPI-Subject \$verified_subject;/ {
    print
    if (core == "1") print "            proxy_hide_header X-Request-Id;"
    print "            proxy_set_header Content-Type $http_content_type;"
    next
}
{ print }
' socket="$1" decision="$3" core="${BLOODAPI_PROTECTED_CORE:-0}" prompts="${BLOODAPI_PROTECTED_PROMPTS:-0}"
