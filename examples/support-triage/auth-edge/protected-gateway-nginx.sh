#!/bin/sh
set -eu

# Compose the pinned auth edge without changing its existing ticket fixture.
# The verifier must separately match GET and POST on the tenant routes.
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$here/gateway-nginx.sh" "$@" | sed \
    -e 's@location /tickets/ {@location /tenants/ {\n            set $bloodapi_method $request_method;@' \
    -e 's/if (\$request_method != GET) { return 405; }/if ($request_method !~ ^(GET|POST)$) { return 405; }/' \
    -e 's/proxy_set_header X-Forwarded-Method GET;/proxy_set_header X-Forwarded-Method $bloodapi_method;/' \
    -e '/proxy_set_header X-BloodAPI-Subject \$verified_subject;/a\
            proxy_set_header Content-Type $http_content_type;'
