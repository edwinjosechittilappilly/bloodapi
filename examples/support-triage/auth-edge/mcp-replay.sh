# Sourced by protected-replay.sh after the real private listener, Ory and nginx start.
set -eu
stage=mcp_client_setup
for tool in node npm; do command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 2; }; done
mkdir "$work/mcp-client"
cp "$here/mcp-client/package.json" "$here/mcp-client/package-lock.json" "$here/mcp-client/witness.mjs" "$work/mcp-client/"
(cd "$work/mcp-client" && npm ci --ignore-scripts --no-audit --no-fund)
stage=mcp_official_client
node "$work/mcp-client/witness.mjs" "$edge/mcp" "$work/auth.header" acme 'Acme billing'
node "$work/mcp-client/witness.mjs" "$edge/mcp" "$work/witness-auth.header" other 'Other billing'

request() { curl --noproxy '*' -sS --max-time 5 -o "$work/body" -D "$work/headers" -w '%{http_code}' "$@"; }
post() {
    method=$1; body=$2; shift 2
    request -H "@$work/auth.header" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
        -H 'MCP-Protocol-Version: 2026-07-28' -H "Mcp-Method: $method" "$@" --data-binary "$body" "$edge/mcp"
}
meta='"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}'
discover="{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"server/discover\",\"params\":{$meta}}"
call_acme="{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",\"arguments\":{\"tenant_id\":\"acme\",\"queue_id\":\"billing\"},$meta}}"
call_other="{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",\"arguments\":{\"tenant_id\":\"other\",\"queue_id\":\"billing\"},$meta}}"
call_absent="{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",\"arguments\":{\"tenant_id\":\"acme\",\"queue_id\":\"absent\"},$meta}}"
stage=mcp_raw_valid
# Absent Origin is valid for non-browser clients; the sentinel is decoded at the host.
test "$(post tools/call "$call_acme" -H 'Mcp-Name: =?base64?bG9va3VwX3F1ZXVl?=')" = 200
jq -e '.result.structuredContent == {"queue_id":"billing","title":"Acme billing"}' "$work/body" >/dev/null
test "$(post tools/call "$call_acme" -H 'Mcp-Name: lookup_queue' -H 'X-BloodAPI-Subject: bob' -H 'X-BloodAPI-Subject: duplicate' -H 'X_BloodAPI_Subject: forged' -H 'X-BloodAPI-Issuer: forged' -H 'X-Forwarded-User: bob' -H 'X-Tenant-ID: other' -H 'Cookie: forged=1')" = 200
jq -e '.result.structuredContent.title == "Acme billing"' "$work/body" >/dev/null
stage=mcp_denial
# No token cannot authenticate by asserting a subject. Cross-tenant and absent are identical.
test "$(request -H 'X-BloodAPI-Subject: agent-demo' -H 'Content-Type: application/json' --data-binary "$call_acme" "$edge/mcp")" = 401
test "$(post tools/call "$call_other" -H 'Mcp-Name: lookup_queue')" = 403
jq -S . "$work/body" > "$work/cross.json"
test "$(post tools/call "$call_absent" -H 'Mcp-Name: lookup_queue')" = 403
jq -S . "$work/body" > "$work/absent.json"
cmp "$work/cross.json" "$work/absent.json"
stage=mcp_origin_and_metadata
# The final counter proves the native listener saw these exact positive Origins,
# not merely that the edge allowed a request whose Origin was lost.
test "$(post server/discover "$discover" -H 'Origin: https://client.example:8443')" = 200
for origin in 'null' 'https://client.example:8443/path' 'https://evil.example'; do
    test "$(post server/discover "$discover" -H "Origin: $origin")" = 403
done
# curl's semicolon syntax emits a literal present-but-empty header.
test "$(post server/discover "$discover" -H 'Origin;')" = 403
test "$(post server/discover "$discover" -H 'Origin: https://client.example:8443' -H 'Origin: https://client.example:8443')" = 403
test "$(post server/discover "$discover" -H 'Mcp-Method: server/discover')" = 400
test "$(post tools/list "$discover")" = 400
jq -e '.id == 1 and .error.code == -32020' "$work/body" >/dev/null
test "$(post tools/call "$call_acme" -H 'Mcp-Name: wrong')" = 400
jq -e '.error.code == -32020' "$work/body" >/dev/null
test "$(post tools/call "$call_acme" -H 'Mcp-Name: =?base64?!!!?=')" = 400
jq -e '.error.code == -32020' "$work/body" >/dev/null
missing='{"jsonrpc":"2.0","id":4,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}'
test "$(post server/discover "$missing")" = 400
jq -e '.error.code == -32602' "$work/body" >/dev/null
unsupported='{"jsonrpc":"2.0","id":5,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2099-01-01","io.modelcontextprotocol/clientCapabilities":{}}}}'
test "$(request -H "@$work/auth.header" -H 'Content-Type: application/json' -H 'MCP-Protocol-Version: 2099-01-01' -H 'Mcp-Method: server/discover' --data-binary "$unsupported" "$edge/mcp")" = 400
jq -e '.id == 5 and .error.code == -32022 and .error.data.supported == ["2026-07-28"]' "$work/body" >/dev/null
test "$(post server/discover '{')" = 400
jq -e '.error.code == -32700 and (has("id") | not)' "$work/body" >/dev/null
test "$(post server/discover '{"jsonrpc":"1.0","id":"known","method":"server/discover"}')" = 400
jq -e '.id == "known" and .error.code == -32600' "$work/body" >/dev/null
test "$(post server/discover '{"jsonrpc":"2.0","id":null,"method":"server/discover"}')" = 400
jq -e '.error.code == -32600 and (has("id") | not)' "$work/body" >/dev/null
unknown="{\"jsonrpc\":\"2.0\",\"id\":6,\"method\":\"initialize\",\"params\":{$meta}}"
test "$(post initialize "$unknown")" = 404
jq -e '.error.code == -32601' "$work/body" >/dev/null
assignment="{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"tools/call\",\"params\":{\"name\":\"assign_queue\",\"arguments\":{},$meta}}"
test "$(post tools/call "$assignment" -H 'Mcp-Name: assign_queue')" = 400
jq -e '.id == 7 and .error.code == -32602' "$work/body" >/dev/null
invalid_extra="{\"jsonrpc\":\"2.0\",\"id\":8,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",\"arguments\":{\"tenant_id\":\"acme\",\"queue_id\":\"billing\",\"write\":true},$meta}}"
invalid_missing="{\"jsonrpc\":\"2.0\",\"id\":9,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",\"arguments\":{\"tenant_id\":\"acme\"},$meta}}"
invalid_absent="{\"jsonrpc\":\"2.0\",\"id\":10,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",$meta}}"
for invalid in "$invalid_extra" "$invalid_missing" "$invalid_absent"; do
    test "$(post tools/call "$invalid" -H 'Mcp-Name: lookup_queue')" = 200
    jq -e '.result.resultType == "complete" and .result.isError == true and
        (.result | has("structuredContent") | not) and (.result.content[0].text | type == "string" and length > 0)' "$work/body" >/dev/null
done
invalid_type="{\"jsonrpc\":\"2.0\",\"id\":11,\"method\":\"tools/call\",\"params\":{\"name\":\"lookup_queue\",\"arguments\":null,$meta}}"
test "$(post tools/call "$invalid_type" -H 'Mcp-Name: lookup_queue')" = 400
jq -e '.id == 11 and .error.code == -32602' "$work/body" >/dev/null
stage=mcp_no_legacy
test "$(request -H "@$work/auth.header" "$edge/mcp")" = 405
test "$(request --path-as-is -H "@$work/auth.header" "$edge/mcp?extra=1")" = 404
test "$(request --path-as-is -H "@$work/auth.header" "$edge//mcp")" = 404
test "$(request --path-as-is -H "@$work/auth.header" "$edge/tenants/acme/tickets/42")" = 404
test "$(post server/discover "$discover" -H 'Mcp-Session-Id: legacy')" = 400
jq -e '.id == 1 and .error.code == -32600' "$work/body" >/dev/null
test "$(post server/discover "$discover" -H 'Mcp-Session-Id;')" = 400
test "$(post server/discover "$discover" -H 'Last-Event-ID: legacy')" = 400
test "$(post server/discover "$discover" -H 'Last-Event-ID;')" = 400
stage=mcp_revocation
curl --noproxy '*' -fsS --max-time 5 -X POST "$issuer_admin/admin/oauth2/introspect" \
    --data-urlencode "token=$token" > "$work/introspection.json"
jq -e '.active == true' "$work/introspection.json" >/dev/null
test "$(curl --noproxy '*' -sS --max-time 5 -o /dev/null -w '%{http_code}' \
    -u "agent-demo:$client_secret" -X POST "$issuer_api/oauth2/revoke" \
    --data-urlencode "token=$token" --data-urlencode 'token_type_hint=access_token')" = 200
test "$(post tools/call "$call_acme" -H 'Mcp-Name: lookup_queue')" = 401
stage=mcp_shutdown
kill -TERM "$app_pid"
wait "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
# Two SDK reads, two positive raw reads, one authorized absent lookup; six
# SDK requests and one raw discovery carried the explicitly allowed Origin.
grep -q '^COUNTERS mcp_reads=5 valid_origins=7$' "$work/app.log"
echo 'PASS MCP real-edge SDK witness, defensive replay, tenant isolation and cleanup'
