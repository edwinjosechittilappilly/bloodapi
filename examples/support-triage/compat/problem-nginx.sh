#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    printf 'Usage: sh %s UPSTREAM_SOCKET PORT\n' "${0##*/}" >&2
    exit 2
fi
upstream=$1
port=$2

problem() {
    status=$1
    native=$2
    slug=$3
    title=$4
    printf '  error_page %s = /_bloodapi_problem_%s;\n' "$native" "$status"
    printf '  location = /_bloodapi_problem_%s { internal; default_type application/problem+json; return %s '\''{"type":"urn:bloodapi:problem:%s","title":"%s","status":%s,"requestId":"$request_id"}'\''; }\n' "$status" "$status" "$slug" "$title" "$status"
}

cat <<'NGINX'
pid nginx.pid;
error_log error.log error;
events { worker_connections 64; }
http {
log_format safe '$status $request_time $request_id';
access_log access.log safe;
client_body_temp_path client_body;
proxy_temp_path proxy;
fastcgi_temp_path fastcgi;
uwsgi_temp_path uwsgi;
scgi_temp_path scgi;
server {
NGINX
printf '  listen 127.0.0.1:%s default_server;\n' "$port"
cat <<'NGINX'
  client_header_buffer_size 1k;
  large_client_header_buffers 2 2k;
  client_max_body_size 1k;
  client_header_timeout 1s;
  client_body_timeout 1s;
  add_header X-Request-Id $request_id always;
NGINX
problem 400 400 malformed-request 'Bad Request'
problem 408 408 request-timeout 'Request Timeout'
problem 413 413 payload-too-large 'Payload Too Large'
problem 414 414 uri-too-long 'URI Too Long'
problem 431 '431 494' headers-too-large 'Request Header Fields Too Large'
problem 501 501 method-not-implemented 'Not Implemented'
cat <<'NGINX'
  location / {
    if ($request_method !~ ^(GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS|TRACE|CONNECT|QUERY)$) { return 501; }
    proxy_set_header X-Request-Id $request_id;
    proxy_set_header Forwarded "";
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-Host "";
    proxy_set_header X-Forwarded-Port "";
    proxy_set_header X-Real-IP "";
    proxy_hide_header X-Request-Id;
    proxy_intercept_errors off;
    proxy_request_buffering on;
    proxy_http_version 1.1;
NGINX
printf '    proxy_pass "http://unix:%s:";\n' "$upstream"
printf '%s\n' '  }' '}' '}'
