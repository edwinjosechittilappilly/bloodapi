# Sourced by protected-replay.sh; all response data and credentials stay private.
cache_request() {
    curl --noproxy '*' -sS --max-time 8 -o "$work/cache.body" -D "$work/cache.headers" -w '%{http_code}' "$@"
}
cache_header() {
    awk -v name="$1" '
        { sub(/\r$/, "") }
        tolower($0) ~ "^" tolower(name) ":" {
            value = $0; sub(/^[^:]*:[[:space:]]*/, "", value); count++
        }
        END { if (count != 1 || value == "") exit 1; print value }
    ' "$2"
}
cache_no_store() {
    test "$(cache_header Cache-Control "$1")" = no-store
}
cache_problem() {
    jq -e --argjson status "$1" '.status == $status and (.requestId | type == "string" and length > 0)' "$work/cache.body" >/dev/null
    test "$(jq -er '.requestId' "$work/cache.body")" = "$(cache_header X-Request-Id "$work/cache.headers")"
    cache_no_store "$work/cache.headers"
    if grep -iq '^ETag:' "$work/cache.headers"; then return 1; fi
}
cache_public_policy() {
    test "$(cache_header Cache-Control "$1")" = 'public, max-age=0, must-revalidate'
    test "$(cache_header Vary "$1")" = X-Catalog-View
}
cache_signal() {
    : > "$BLOODAPI_CACHE_CONTROL_DIR/$1"
    timeout 8 sh -c 'until [ -f "$1" ]; do sleep .02; done' sh "$BLOODAPI_CACHE_CONTROL_DIR/$1.ack"
}
cache_raw_304() {
    "$work/cache-wire" "$@" > "$work/cache.raw"
    # cache-wire reads until actual socket EOF and refuses any byte after the 304 head.
    grep -Eq '^HTTP/1\.1 304 ' "$work/cache.raw"
}

stage=cache_positive_control
test "$(cache_request "$edge/_cache_control")" = 200
test "$(cache_header Cache-Control "$work/cache.headers")" = 'public, max-age=60'
test "$(cache_header X-Fixture-Cache "$work/cache.headers")" = MISS
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.headers")" = 200
test "$(cache_request "$edge/_cache_control")" = 200
test "$(cache_header Cache-Control "$work/cache.headers")" = 'public, max-age=60'
test "$(cache_header X-Fixture-Cache "$work/cache.headers")" = HIT
test "$(cat "$work/cache.body")" = 'synthetic public cache control'

stage=cache_public_catalog
test "$(cache_request "$edge/categories")" = 200
jq -e '.category == "billing"' "$work/cache.body" >/dev/null
cache_public_policy "$work/cache.headers"
tag=$(cache_header ETag "$work/cache.headers")
test "$(cache_request -H 'X-Catalog-View: unknown' -H "If-None-Match: $tag" "$edge/categories")" = 422
cache_problem 422
test "$(cache_request -H 'X-Catalog-View;' -H 'If-None-Match: *' "$edge/categories")" = 422
cache_problem 422
test "$(cache_request -X GET --data-binary 'synthetic body must not reach origin' \
    -H 'Authorization: Bearer synthetic-forged' -H 'Cookie: synthetic=secret' \
    -H 'X-BloodAPI-Subject: forged' -H 'X-Forwarded-User: forged' \
    -H 'X-Catalog-View: alternate' "$edge/categories")" = 200
jq -e '.category == "technical"' "$work/cache.body" >/dev/null
cache_public_policy "$work/cache.headers"
test "$(cache_request -H 'X-Catalog-View: default' -H 'X-Catalog-View: alternate' "$edge/categories")" = 422
cache_problem 422
# Invalid octets are tested on the isolated Unix transport, not normalized by nginx.
invalid_view=$(printf '\377')
test "$(curl --noproxy '*' --unix-socket "$socket" -sS --max-time 8 -o "$work/cache.body" -D "$work/cache.headers" -w '%{http_code}' \
    -H "X-Catalog-View: $invalid_view" -H 'If-None-Match: *' -H 'X-Request-Id: 0123456789abcdef0123456789abcdef' 'http://localhost/categories')" = 422
cache_problem 422
# nginx may reject repeated If-None-Match field lines before proxying; the
# native conditional parser separately tests multi-field combination.
test "$(cache_request --path-as-is "$edge/%63ategories")" = 404
test "$(cache_request "$edge/categories?unexpected=1")" = 404
for condition in "$tag" "W/$tag" "\"other\", $tag" '*'; do
    cache_raw_304 tcp "$proxy_port" /categories - "$condition" -
    cache_public_policy "$work/cache.raw"
    test "$(cache_header ETag "$work/cache.raw")" = "$tag"
    test "$(cache_header X-Fixture-Upstream-Status "$work/cache.raw")" = 304
done
cache_raw_304 unix "$socket" /categories - "$tag" -
cache_public_policy "$work/cache.raw"
test "$(cache_header ETag "$work/cache.raw")" = "$tag"
test "$(cache_request -H 'X-Catalog-View: alternate' "$edge/categories")" = 200
jq -e '.category == "technical"' "$work/cache.body" >/dev/null
cache_public_policy "$work/cache.headers"
alt_tag=$(cache_header ETag "$work/cache.headers")
test "$tag" != "$alt_tag"
cache_raw_304 tcp "$proxy_port" /categories - "$alt_tag" alternate
cache_public_policy "$work/cache.raw"
test "$(cache_header ETag "$work/cache.raw")" = "$alt_tag"
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.raw")" = 304
stage=cache_catalog_mutation
cache_signal catalog-v2
test "$(cache_request -H "If-None-Match: $tag" "$edge/categories")" = 200
jq -e '.category == "account"' "$work/cache.body" >/dev/null
cache_public_policy "$work/cache.headers"
new_tag=$(cache_header ETag "$work/cache.headers")
test "$new_tag" != "$tag"
test "$(cache_request -H 'X-Catalog-View: alternate' -H "If-None-Match: $alt_tag" "$edge/categories")" = 200
jq -e '.category == "service"' "$work/cache.body" >/dev/null
cache_public_policy "$work/cache.headers"
new_alt_tag=$(cache_header ETag "$work/cache.headers")
test "$new_alt_tag" != "$alt_tag"
test "$new_alt_tag" != "$new_tag"
cache_raw_304 tcp "$proxy_port" /categories - "$new_tag" -
cache_public_policy "$work/cache.raw"
test "$(cache_header ETag "$work/cache.raw")" = "$new_tag"
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.raw")" = 304

stage=cache_ticket_scope
agent_ticket=$edge/tenants/acme/tickets/42
other_ticket=$edge/tenants/other/tickets/42
test "$(cache_request "$agent_ticket")" = 401
cache_no_store "$work/cache.headers"
if grep -iq '^ETag:' "$work/cache.headers"; then exit 1; fi
test "$(cache_request -H "@$work/auth.header" "$agent_ticket")" = 200
jq -e '.id == 42 and .title == "Incorrect invoice"' "$work/cache.body" >/dev/null
cache_no_store "$work/cache.headers"
test "$(cache_header X-Fixture-Cache "$work/cache.headers")" = MISS
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.headers")" = 200
ticket_tag=$(cache_header ETag "$work/cache.headers")
test "$(cache_request -H "@$work/auth.header" "$agent_ticket")" = 200
jq -e '.id == 42 and .title == "Incorrect invoice"' "$work/cache.body" >/dev/null
cache_no_store "$work/cache.headers"
test "$(cache_header X-Fixture-Cache "$work/cache.headers")" = MISS
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.headers")" = 200
# The cache key intentionally does not vary by bearer; a cached protected
# response would leak this same URI to the other authenticated principal.
test "$(cache_request -H "@$work/witness-auth.header" "$agent_ticket")" = 404
cache_no_store "$work/cache.headers"
if grep -iq '^ETag:' "$work/cache.headers"; then exit 1; fi
if grep -q 'Incorrect invoice' "$work/cache.body"; then exit 1; fi
test "$(cache_request -H "@$work/witness-auth.header" "$other_ticket")" = 200
jq -e '.id == 42 and .title == "Printer offline"' "$work/cache.body" >/dev/null
cache_no_store "$work/cache.headers"
test "$(cache_header X-Fixture-Cache "$work/cache.headers")" = MISS
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.headers")" = 200
printf 'X-BloodAPI-Subject: agent-demo\n' > "$work/private-agent.header"
# A private direct request uses the verified-subject interface rather than a bearer.
test "$(curl --noproxy '*' --unix-socket "$socket" -sS --max-time 8 -o "$work/cache.body" -D "$work/cache.headers" -w '%{http_code}' -H "@$work/private-agent.header" 'http://localhost/tenants/acme/tickets/42')" = 200
cache_no_store "$work/cache.headers"
test "$(cache_header ETag "$work/cache.headers")" = "$ticket_tag"
cache_raw_304 tcp "$proxy_port" /tenants/acme/tickets/42 "$work/auth.header" "$ticket_tag" -
cache_no_store "$work/cache.raw"
test "$(cache_header ETag "$work/cache.raw")" = "$ticket_tag"
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.raw")" = 304
cache_raw_304 unix "$socket" /tenants/acme/tickets/42 "$work/private-agent.header" "$ticket_tag" -
cache_no_store "$work/cache.raw"
test "$(cache_header ETag "$work/cache.raw")" = "$ticket_tag"
test "$(cache_request -H "@$work/auth.header" "$edge/tenants/other/tickets/42")" = 404
cache_no_store "$work/cache.headers"
test "$(jq -er '.requestId' "$work/cache.body")" = "$(cache_header X-Request-Id "$work/cache.headers")"
jq -S 'del(.requestId)' "$work/cache.body" > "$work/cache-cross.json"
test "$(cache_request -H "@$work/auth.header" "$edge/tenants/acme/tickets/999")" = 404
cache_no_store "$work/cache.headers"
test "$(jq -er '.requestId' "$work/cache.body")" = "$(cache_header X-Request-Id "$work/cache.headers")"
jq -S 'del(.requestId)' "$work/cache.body" > "$work/cache-absent.json"
cmp "$work/cache-cross.json" "$work/cache-absent.json"

stage=cache_stream_no_reuse
cache_stream() {
    stream_gate=$1
    stream_direct=$2
    stream_tenant=$3
    stream_auth=$4
    stream_title_bytes=$5
    rm -f "$work/cache-stream.fifo" "$work/cache-stream.headers"
    mkfifo "$work/cache-stream.fifo"
    if [ "$stream_direct" = 1 ]; then
        curl --noproxy '*' --unix-socket "$socket" -sS -N --max-time 15 -D "$work/cache-stream.headers" -H "@$work/private-agent.header" 'http://localhost/tenants/acme/exports/42/events' > "$work/cache-stream.fifo" &
    else
        curl --noproxy '*' -sS -N --max-time 15 -D "$work/cache-stream.headers" -H "@$stream_auth" "$edge/tenants/$stream_tenant/exports/42/events" > "$work/cache-stream.fifo" &
    fi
    stream_curl_pid=$!
    event= data= progress=0 complete=0
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf '%s' "$line" | tr -d '\r')
        if [ "$complete" = 1 ]; then return 1; fi
        case "$line" in
            'event: '*)
                test -z "$event"
                test -z "$data"
                event=${line#event: } ;;
            'data: '*)
                test -n "$event"
                test -z "$data"
                data=${line#data: } ;;
            '')
                case "$event" in
                    progress)
                        test "$complete" = 0
                        printf '%s\n' "$data" | jq -e '(.completed | type == "number" and . > 0) and (.total | type == "number" and . > 0) and .completed <= .total' >/dev/null
                        progress=$((progress + 1))
                        if [ "$stream_gate" = 1 ]; then
                            test ! -e "$BLOODAPI_SSE_CONTROL_DIR/release"
                            : > "$BLOODAPI_SSE_CONTROL_DIR/release"
                            stream_gate=0
                        fi ;;
                    complete)
                        test "$progress" -gt 0
                        test "$complete" = 0
                        test "$stream_gate" = 0
                        printf '%s\n' "$data" | jq -e --argjson bytes "$stream_title_bytes" '.exported == 1 and .title_bytes == $bytes' >/dev/null
                        complete=1 ;;
                    error) return 1 ;;
                    '') : ;;
                    *) return 1 ;;
                esac
                event= data= ;;
            ':'*) test -z "$event"; test -z "$data" ;;
            *) return 1 ;;
        esac
    done < "$work/cache-stream.fifo"
    wait "$stream_curl_pid"
    stream_curl_pid=
    test "$stream_gate" = 0
    test "$progress" -gt 0
    test "$complete" = 1
    test -z "$event"
    test -z "$data"
    tr -d '\r' < "$work/cache-stream.headers" > "$work/cache-stream.normalized"
    grep -Eiq '^HTTP/[0-9.]+ 200([[:space:]]|$)' "$work/cache-stream.normalized"
    test "$(cache_header Content-Type "$work/cache-stream.normalized")" = text/event-stream
    cache_no_store "$work/cache-stream.normalized"
    if [ "$stream_direct" = 0 ]; then
        test "$(cache_header X-Fixture-Cache "$work/cache-stream.normalized")" = MISS
        test "$(cache_header X-Fixture-Upstream-Status "$work/cache-stream.normalized")" = 200
    fi
}
cache_stream 1 0 acme "$work/auth.header" 17
cache_stream 0 0 acme "$work/auth.header" 17
cache_stream 0 1 acme "$work/auth.header" 17
test "$(cache_request -H "@$work/witness-auth.header" "$edge/tenants/acme/exports/42/events")" = 404
cache_problem 404
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.headers")" = 404
if grep -q 'Incorrect invoice\|event: complete' "$work/cache.body"; then exit 1; fi
test "$(curl --noproxy '*' --unix-socket "$socket" -sS --max-time 8 -o "$work/cache.body" -D "$work/cache.headers" -w '%{http_code}' \
    -H 'X-BloodAPI-Subject: bob' -H 'X-Request-Id: 0123456789abcdef0123456789abcdef' 'http://localhost/tenants/acme/exports/42/events')" = 404
cache_problem 404
if grep -q 'Incorrect invoice\|event: complete' "$work/cache.body"; then exit 1; fi
cache_stream 0 0 other "$work/witness-auth.header" 15

stage=cache_current_grant
cache_signal revoke-agent-read
# Send the identical raw request that received the origin 304 before revocation.
"$work/cache-wire" tcp "$proxy_port" /tenants/acme/tickets/42 "$work/auth.header" "$ticket_tag" - 403 > "$work/cache.raw"
cache_no_store "$work/cache.raw"
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.raw")" = 403
if grep -iq '^ETag:' "$work/cache.raw"; then exit 1; fi
if grep -q 'Incorrect invoice' "$work/cache.raw"; then exit 1; fi
test "$(cache_request -H "@$work/auth.header" -H "If-None-Match: $ticket_tag" "$agent_ticket")" = 403
jq -e '.status == 403 and (.requestId | type == "string" and length > 0)' "$work/cache.body" >/dev/null
test "$(jq -er '.requestId' "$work/cache.body")" = "$(cache_header X-Request-Id "$work/cache.headers")"
cache_no_store "$work/cache.headers"
if grep -iq '^ETag:' "$work/cache.headers"; then exit 1; fi
if grep -q 'Incorrect invoice' "$work/cache.body"; then exit 1; fi
test "$(cache_header X-Fixture-Upstream-Status "$work/cache.headers")" = 403
test "$(cache_request -H "@$work/witness-auth.header" "$other_ticket")" = 200
jq -e '.id == 42 and .title == "Printer offline"' "$work/cache.body" >/dev/null
cache_no_store "$work/cache.headers"
test "$(cache_header X-Fixture-Cache "$work/cache.headers")" = MISS
stage=cache_cleanup
kill -TERM "$app_pid"
timeout 10 tail --pid="$app_pid" -f /dev/null
wait "$app_pid"
app_pid=
test ! -e "${socket%/*}"
socket=
echo 'PASS cache-safe catalog, current authorization, private and proxy no-store, and shared-cache controls'
