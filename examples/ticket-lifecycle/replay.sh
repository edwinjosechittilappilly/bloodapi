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
check_head() {
    perl - "$port" "$1" "$2" <<'PERL'
use strict;
use warnings;
use IO::Socket::INET;
my ($port, $path, $expected) = @ARGV;
sub exchange {
    my ($method) = @_;
    my $socket = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 3) or die "connect: $!";
    print $socket "$method $path HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n" or die "write: $!";
    local $SIG{ALRM} = sub { die "timed out reading $method $path\n" };
    alarm 3;
    local $/;
    my $wire = <$socket>;
    alarm 0;
    defined $wire or die "empty $method response\n";
    my ($head, $body) = split /\r\n\r\n/, $wire, 2;
    defined $body or die "incomplete $method response\n";
    my ($status) = $head =~ m{^HTTP/1\.[01] (\d{3}) } or die "bad $method status\n";
    my ($length) = $head =~ /^content-length:\s*(\d+)\s*$/im;
    my ($type) = $head =~ /^content-type:\s*([^\r\n]+)\r?$/im;
    defined $length && defined $type or die "missing $method representation headers\n";
    return ($status, $length, $type, $body);
}
my @get = exchange('GET');
my @head = exchange('HEAD');
$get[0] eq $expected && $head[0] eq $expected or die "GET/HEAD status mismatch for $path: $get[0]/$head[0]\n";
$get[1] == length($get[3]) or die "GET Content-Length mismatch for $path\n";
$head[1] == $get[1] && $head[2] eq $get[2] or die "HEAD representation headers differ for $path\n";
length($head[3]) == 0 or die "HEAD sent a body for $path\n";
print "GET/HEAD $path -> $expected, representation headers match, HEAD body empty\n";
PERL
}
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
request PUT /tickets/1 200 '{"title":"Printer offline","status":"pending"}'
jq -e '.title == "Printer offline" and .status == "pending"' "$tmp/body" >/dev/null
request PUT /tickets/1 422 '{"title":"Incomplete"}'
request GET /tickets/1 200
jq -e '.title == "Printer offline" and .status == "pending"' "$tmp/body" >/dev/null
request PATCH /tickets/1 200 '{"status":"resolved"}'
jq -e '.title == "Printer offline" and .status == "resolved"' "$tmp/body" >/dev/null
request PATCH /tickets/1 422 '{"status":42}'
request GET /tickets/1 200
jq -e '.title == "Printer offline" and .status == "resolved"' "$tmp/body" >/dev/null
check_head '/tickets?status=open' 200
check_head '/tickets?status=resolved' 200
check_head /tickets 400
check_head /tickets/1 200
check_head /tickets/2 404
request HEAD /missing 404
request OPTIONS /tickets 200
grep -i '^Allow:.*GET, POST, HEAD, OPTIONS' "$tmp/headers" >/dev/null
request PUT /tickets 405
for method in GET HEAD POST OPTIONS; do
    tr -d '\r' < "$tmp/headers" | grep -i '^Allow:' | grep -E "(^|[ ,:])$method([ ,]|$)" >/dev/null
done
request OPTIONS /tickets/1 405
request OPTIONS /missing 404
request DELETE /tickets/1 200
jq -e '.id == 1 and .deleted == true' "$tmp/body" >/dev/null
request DELETE /tickets/1 404
request GET /tickets/1 404
request GET /tickets/2 404
request GET /not-a-route 404
printf '%s\n' 'Replay passed.'
