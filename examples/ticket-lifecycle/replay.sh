#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    rm -r "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
"${BLOOD:-blood}" --frozen build ticket_lifecycle.main -o "$tmp/server"
"$tmp/server" >"$tmp/log" 2>&1 & pid=$!
attempts=0
until grep -Eq '^PORT [0-9]+$' "$tmp/log"; do
    if ! kill -0 "$pid" 2>/dev/null || [ "$attempts" -ge 100 ]; then
        echo 'Ticket server failed to announce its port' >&2
        cat "$tmp/log" >&2
        exit 1
    fi
    attempts=$((attempts + 1)); sleep .05
done
port=$(sed -n 's/^PORT //p' "$tmp/log")
base=http://127.0.0.1:$port
request() {
    method=$1 path=$2 expected=$3 body=${4-}
    if [ -n "$body" ]; then
        status=$(curl --noproxy '*' -sS --max-time 3 -o "$tmp/body" -D "$tmp/headers" -w '%{http_code}' -X "$method" -H 'Content-Type: application/json' --data "$body" "$base$path")
    elif [ "$method" = HEAD ]; then
        status=$(curl --noproxy '*' -sS --max-time 3 -o /dev/null -D "$tmp/headers" -w '%{http_code}' -I "$base$path")
        : > "$tmp/body"
    else
        status=$(curl --noproxy '*' -sS --max-time 3 -o "$tmp/body" -D "$tmp/headers" -w '%{http_code}' -X "$method" "$base$path")
    fi
    [ "$status" = "$expected" ] || { echo "$method $path: expected $expected, got $status" >&2; cat "$tmp/body" >&2; exit 1; }
    printf '%s %s -> %s\n' "$method" "$path" "$status"
}
request GET '/tickets?status=open' 200
jq -e '.tickets == []' "$tmp/body" >/dev/null
request GET /tickets 400
request GET /tickets/1 404
request POST /tickets 422 '{"title":42,"status":"open"}'
jq -e '.errors[0].pointer == "/title"' "$tmp/body" >/dev/null
request POST /tickets 400 '{'
request POST /tickets 201 '{"title":"Printer jam","status":"open"}'
jq -e '.id == 1 and .title == "Printer jam" and .status == "open"' "$tmp/body" >/dev/null
request POST /tickets 409 '{"title":"Second","status":"open"}'
request GET '/tickets?status=open' 200
jq -e '.tickets[0].title == "Printer jam"' "$tmp/body" >/dev/null
request GET '/tickets?status=closed' 200
jq -e '.tickets == []' "$tmp/body" >/dev/null
request GET /tickets/1 200
jq -e '.title == "Printer jam"' "$tmp/body" >/dev/null
request PUT /tickets/1 200 '{"title":"Printer offline","status":"open"}'
jq -e '.title == "Printer offline" and .status == "open"' "$tmp/body" >/dev/null
request PUT /tickets/1 422 '{"title":"Incomplete"}'
request PATCH /tickets/1 200 '{"status":"resolved"}'
jq -e '.title == "Printer offline" and .status == "resolved"' "$tmp/body" >/dev/null
request PATCH /tickets/1 422 '{"status":42}'
request GET /tickets/1 200
jq -e '.title == "Printer offline" and .status == "resolved"' "$tmp/body" >/dev/null
request HEAD /tickets 200
request HEAD /missing 404
request OPTIONS /tickets 200
grep -i '^Allow:.*GET, POST, HEAD, OPTIONS' "$tmp/headers" >/dev/null
request OPTIONS /missing 404
request DELETE /tickets/1 200
jq -e '.id == 1 and .deleted == true' "$tmp/body" >/dev/null
request DELETE /tickets/1 404
request GET /tickets/1 404
request GET /tickets/2 404
request GET /not-a-route 404
printf '%s\n' 'Replay passed.'
