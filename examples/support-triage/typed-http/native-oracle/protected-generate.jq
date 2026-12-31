# Reject schema constructs whose semantics the replay validator does not implement.
def only($allowed): type == "object" and ((keys - $allowed) | length == 0);
def supported:
  if type != "object" then false
  elif has("oneOf") then
    only(["oneOf"]) and (.oneOf | type == "array" and length > 0 and all(.[]; supported))
  elif .type == "object" then
    only(["type", "properties", "required", "additionalProperties"]) and
    (.properties | type == "object" and all(to_entries[]; (.key | test("^[A-Za-z_][A-Za-z0-9_]*$")) and (.value | supported))) and
    ((.required // []) as $r | ($r | type == "array" and all(.[]; type == "string") and length == (unique | length)) and (($r - (.properties | keys)) | length == 0)) and
    ((has("additionalProperties") | not) or .additionalProperties == false)
  elif .type == "string" then
    only(["type", "minLength", "enum"]) and
    ((has("minLength") | not) or (.minLength | type == "number" and . >= 0 and floor == .)) and
    ((has("enum") | not) or (.enum | type == "array" and length > 0 and all(.[]; type == "string") and length == (unique | length)))
  elif .type == "integer" then only(["type"])
  elif .type == "array" then
    only(["type", "items", "minItems"]) and (.items | supported) and
    ((has("minItems") | not) or (.minItems | type == "number" and . >= 0 and floor == .))
  else false end;
def closed($names): .type == "object" and .additionalProperties == false and (.properties | keys == ($names | sort)) and (.required | sort == ($names | sort));
def declarations($name):
  if has("oneOf") then [.oneOf | to_entries[] | . as $e | $e.value | declarations($name + "Variant" + ($e.key | tostring))] | join("")
  elif .type == "object" then
    . as $obj |
    ([$obj.properties | to_entries[] | select(.value.type == "object" or .value.type == "array") | . as $f |
      (if $f.value.type == "array" then $f.value.items else $f.value end) | declarations($name + "Field" + ($f.key | tostring | @base64 | gsub("[^A-Za-z0-9]"; ""))) ] | join("")) +
    "@derive(std.Json)\nstruct \($name) {\n" +
    ([$obj.properties | to_entries[] | . as $f |
      ($name + "Field" + ($f.key | @base64 | gsub("[^A-Za-z0-9]"; ""))) as $nested |
      (if $f.value.type == "string" then "str" elif $f.value.type == "integer" then "i64" elif $f.value.type == "object" then $nested elif $f.value.type == "array" then "Vec<\($nested)>" else error("unsupported DTO") end) as $ty |
      "    @std.Json(rename: \($f.key | tojson)) f\($f.key | @base64 | gsub("[^A-Za-z0-9]"; "")): " + (if (($obj.required // []) | index($f.key)) != null then $ty else "Option<\($ty)> = .None" end) + ",\n"] | join("")) + "}\n\n"
  else error("unsupported nested DTO") end;
if .openapi != "3.1.0" then error("OpenAPI 3.1.0 required") else . end |
[.paths | to_entries[] | .key as $path | .value | to_entries[] | select(.value.operationId == "classifyTicket") | {path:$path, method:.key, op:.value}] as $found |
if ($found | length) != 1 or $found[0].path != "/prompts/ticket-classification" or $found[0].method != "post" then error("classifyTicket route") else . end |
if .components.securitySchemes.bearerAuth != {type:"http",scheme:"bearer"} then error("bearer scheme") else . end |
$found[0].op as $op |
if ($op | only(["operationId","security","parameters","requestBody","responses"]) | not) or $op.security != [{bearerAuth:[]}] or $op.parameters != [{name:"X-Tenant-ID",in:"header",required:true,schema:{type:"string"}}] then error("protected bindings") else . end |
if $op.requestBody != {required:true,content:{"application/json":{schema:$op.requestBody.content["application/json"].schema}}} then error("request body") else . end |
$op.requestBody.content["application/json"].schema as $input |
$op.responses["200"].content["application/json"].schema as $output |
if ($input | supported and closed(["ticket_id"])) | not then error("unsupported request schema") else . end |
if ($output | supported and only(["oneOf"]) and (.oneOf | length == 2) and ([.oneOf[] | select(closed(["outcome","category","urgency","prompt_revision"]))] | length == 1) and ([.oneOf[] | select(closed(["outcome","prompt_revision"]))] | length == 1) and ([.oneOf[].properties.outcome.enum[]] | sort == ["classified","review_required"])) | not then error("unsupported response union") else . end |
if ([$output.oneOf[] | select(.properties.outcome.enum == ["classified"]) | .properties.category.type == "string" and .properties.urgency.type == "string" and .properties.prompt_revision.type == "string"] != [true]) or ([$output.oneOf[] | select(.properties.outcome.enum == ["review_required"]) | .properties.prompt_revision.type == "string"] != [true]) or $input.properties.ticket_id.type != "string" then error("unsupported DTO fields") else . end |
if ($op.responses | type != "object" or (has("200") | not) or (all(to_entries[]; (.key | test("^(200|[45][0-9][0-9])$")) and (.value | only(["description","content"])) and (.value.description | type == "string") and (.value.content | type == "object" and length == 1) and (.value.content[if .key == "200" then "application/json" else "application/problem+json" end] | only(["schema"]) and (.schema | supported))) | not)) then error("unsupported responses") else . end |
"namespace protected_generated\n\n" + ($input | declarations("Input")) + ($output | declarations("Output")) + ([$op.responses | to_entries[] | select(.key != "200") | . as $r | $r.value.content["application/problem+json"].schema | declarations("Problem" + $r.key)] | join("")) +
"fn replay(port: u64, token_path: str, tenant: str, request_path: str, status: u64, response_path: str) -> bool needs { http.Client, std.sys.Fs } fails { http.ClientError, http.InvalidHeader, std.json.Bad, std.Malformed, std.NotFound, std.sys.IoError } {\n" +
"    let input = std.json.decode<Input>(std.sys.Fs.read_text(request_path)?)?\n" +
"    let authorization = \"Bearer \"\n    authorization.push(std.sys.Fs.read_text(token_path)?)\n" +
"    let url = \"http://127.0.0.1:${port}/prompts/ticket-classification\"\n" +
"    let request = http.ClientRequest.post(url).with_json_body(std.json.encode(input)).with_header(\"X-Tenant-ID\", tenant)?.with_header(\"Authorization\", authorization)?\n" +
"    let response = http.Client.execute(request.with_timeout(http.ClientTimeout { total_ms: 10000u64 }).with_max_response_bytes(65536u64))?\n" +
"    if response.status.to_u64() != status { return false }\n" +
"    let retry_count = 0u64\n    let id_count = 0u64\n    for header in response.headers.entries() {\n        let name = std.text.lower(header.name)\n        if name == \"retry-after\" { retry_count += 1u64 }\n        if name == \"x-request-id\" { id_count += 1u64 }\n    }\n" +
"    let retry = response.headers.get_all(\"Retry-After\")\n    if retry_count != retry.len() { return false }\n    if status != 429u64 {\n        if retry_count != 0u64 { return false }\n    } else {\n        if retry_count > 1u64 { return false }\n        if retry_count == 1u64 {\n            let seconds = retry[0u64]\n            if seconds.len() == 0u64 { return false }\n            for c in seconds.chars() { if c < 48u32 || c > 57u32 { return false } }\n            if (std.num.parse_u64(seconds) ?? 0u64) == 0u64 { return false }\n        }\n    }\n" +
"    let ids = response.headers.get_all(\"X-Request-Id\")\n    if id_count != 1u64 || ids.len() != 1u64 || ids[0u64].len() == 0u64 { return false }\n" +
"    let value = std.json.Value.parse(response.text()?)?\n" +
"    if status == 200u64 {\n        if response.headers.get(\"Content-Type\") != .Some(\"application/json\") { return false }\n" +
"        let outcome = value.get(\"outcome\")?.as_str() ?? \"\"\n" +
([$output.oneOf | to_entries[] | . as $variant | "        " + (if $variant.key == 0 then "if" else "else if" end) + " outcome == " + ($variant.value.properties.outcome.enum[0] | tojson) + " { let decoded = response.json<OutputVariant\($variant.key)>()?; let checked = std.json.encode(decoded) }\n"] | join("")) +
"        else { return false }\n    } else {\n        if response.headers.get(\"Content-Type\") != .Some(\"application/problem+json\") || value.get(\"requestId\")?.as_str() != .Some(ids[0u64].clone()) { return false }\n" +
([$op.responses | to_entries | map(select(.key != "200")) | to_entries[] | . as $entry | "        " + (if $entry.key == 0 then "if" else "else if" end) + " status == \($entry.value.key)u64 { let decoded = response.json<Problem\($entry.value.key)>()?; let checked = std.json.encode(decoded) }\n"] | join("")) +
"        else { return false }\n    }\n    std.sys.Fs.write(response_path, response.body)?\n    true\n}\n" +
"pub fn main() -> u8 {\n    provide { std.sys.Host, tls.Disabled, http.DnsLookup, http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true }) } {\n" +
"        let port = std.num.parse_u64(std.sys.Env.arg(0u64) ?? \"\") ?? 0u64\n        let token_path = std.sys.Env.arg(1u64) ?? \"\"\n        let tenant = std.sys.Env.arg(2u64) ?? \"\"\n        let request_path = std.sys.Env.arg(3u64) ?? \"\"\n        let status = std.num.parse_u64(std.sys.Env.arg(4u64) ?? \"\") ?? 0u64\n        let response_path = std.sys.Env.arg(5u64) ?? \"\"\n" +
"        if port == 0u64 || port > 65535u64 || token_path == \"\" || tenant == \"\" || request_path == \"\" || status == 0u64 || response_path == \"\" || std.sys.Env.arg(6u64) is .Some { return 2u8 }\n" +
"        let ok = try { replay(port, token_path, tenant, request_path, status, response_path)? } catch { _ => false }\n        if ok { 0u8 } else { std.sys.Stdio.eprintln(\"Generated protected client failed\"); 1u8 }\n    }\n}\n"
