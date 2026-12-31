#!/bin/sh
set -eu

# Transform the pinned edge; the public fixture remains unchanged.
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$here/gateway-nginx.sh" "$@" | awk '
/    map \$verified_subject \$ticket_location \{/ {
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
/            proxy_set_header X-BloodAPI-Subject \$verified_subject;/ {
    print
    print "            proxy_set_header Content-Type $http_content_type;"
    next
}
{ print }
' socket="$1" decision="$3"
