"""Qualification-only nginx configuration for the C02 refusal profile."""

import json


PROBLEMS = {
    400: ("malformed-request", "Bad Request"),
    408: ("request-timeout", "Request Timeout"),
    413: ("payload-too-large", "Payload Too Large"),
    414: ("uri-too-long", "URI Too Long"),
    431: ("headers-too-large", "Request Header Fields Too Large"),
    501: ("method-not-implemented", "Not Implemented"),
}


def configure(directory, upstream, port):
    mappings = []
    locations = []
    for status, (slug, title) in PROBLEMS.items():
        native = "431 494" if status == 431 else str(status)
        mappings.append(f"error_page {native} = /_bloodapi_problem_{status};")
        payload = json.dumps({
            "type": f"urn:bloodapi:problem:{slug}", "title": title,
            "status": status, "requestId": "$request_id",
        }, separators=(",", ":"))
        locations.append(f"location = /_bloodapi_problem_{status} {{ internal; default_type application/problem+json; return {status} '{payload}'; }}")
    return f'''pid {directory}/nginx.pid;
error_log {directory}/error.log error;
events {{ worker_connections 64; }}
http {{
log_format safe '$status $request_time $request_id';
access_log {directory}/access.log safe;
client_body_temp_path {directory}/client_body;
proxy_temp_path {directory}/proxy;
fastcgi_temp_path {directory}/fastcgi;
uwsgi_temp_path {directory}/uwsgi;
scgi_temp_path {directory}/scgi;
server {{
  listen 127.0.0.1:{port} default_server;
  client_header_buffer_size 1k;
  large_client_header_buffers 2 2k;
  client_max_body_size 1k;
  client_header_timeout 1s;
  client_body_timeout 1s;
  add_header X-Request-Id $request_id always;
  {' '.join(mappings)}
  {' '.join(locations)}
  location / {{
    if ($request_method !~ ^(GET|HEAD|POST|PUT|PATCH|DELETE|OPTIONS|TRACE|CONNECT|QUERY)$) {{ return 501; }}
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
    proxy_pass http://unix:{upstream}:;
  }}
}}
}}
'''
