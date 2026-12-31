#!/bin/sh
# Run already-built binaries against the staged examples; the oracle remains independent.
set -eu
if [ "$#" -ne 4 ]; then
    echo "Usage: sh $0 CORE_CHECK TYPED_SERVER HELLO_SERVER HELLO_CLIENT" >&2
    exit 2
fi
observer=$1
listener=$2
hello=$3
client=$4
evidence=${BLOODAPI_CORE_EVIDENCE_DIR-}
if [ "${BLOODAPI_CORE_EVIDENCE_DIR+x}" ]; then
    # Reject shared, symlinked, non-owned, or previously used destinations.
    if ! /usr/bin/perl -e '
        my @s = lstat($ARGV[0]);
        exit 1 unless @s && -d _ && !-l _ && $s[4] == $< && ($s[2] & 0777) == 0700;
        opendir(my $d, $ARGV[0]) or exit 1;
        exit scalar(grep { $_ ne "." && $_ ne ".." } readdir($d)) ? 1 : 0;
    ' "$evidence"; then
        echo 'Evidence directory must be an empty, private, owned directory' >&2
        exit 1
    fi
fi
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-native-core.XXXXXXXX")
pid=
worker=
stop_tree() {
    root=$1
    [ -n "$root" ] || return 0
    # Capture descendants before signalling the parent, so they cannot escape
    # cleanup by being reparented when it exits.
    members=$(ps -A -o pid= -o ppid= | awk -v root="$root" '
        { pid[NR] = $1; parent[NR] = $2 }
        END {
            found[root] = 1
            for (pass = 0; pass < NR; pass++) {
                changed = 0
                for (i = 1; i <= NR; i++)
                    if ((parent[i] in found) && !(pid[i] in found)) {
                        found[pid[i]] = 1
                        changed = 1
                    }
                if (!changed) break
            }
            for (id in found) print id
        }')
    kill -TERM $members 2>/dev/null || :
    tries=0
    while [ "$tries" -lt 20 ]; do
        alive=
        for member in $members; do
            if kill -0 "$member" 2>/dev/null; then alive=1; break; fi
        done
        [ -n "$alive" ] || break
        tries=$((tries + 1))
        sleep .05
    done
    kill -KILL $members 2>/dev/null || :
    wait "$root" 2>/dev/null || :
}
stop() { stop_tree "$pid"; pid=; }
cleanup() {
    trap - EXIT HUP INT TERM
    stop_tree "$worker"
    stop
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
run_worker() {
    "$@" & worker=$!
    if wait "$worker"; then
        worker=
    else
        status=$?
        worker=
        return "$status"
    fi
}
await_event() {
    pattern=$1
    log=$2
    attempts=0
    until grep -q "$pattern" "$log"; do
        if ! kill -0 "$pid" 2>/dev/null || [ "$attempts" -ge 100 ]; then
            echo 'Listener failed to announce its port' >&2
            cat "$log" >&2
            return 1
        fi
        attempts=$((attempts + 1)); sleep .05
    done
}
"$listener" >"$tmp/typed.out" 2>"$tmp/typed.log" & pid=$!
await_event '^PORT [0-9][0-9]*$' "$tmp/typed.log"
port=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$tmp/typed.log")
sed -n 's/^OPENAPI //p' "$tmp/typed.log" >"$tmp/openapi.json"
run_worker "$observer" "$port" "$tmp/openapi.json"
run_worker sh "$here/../typed-http/native-oracle/replay.sh" --live "$port" "$tmp/openapi.json"
if [ "${BLOODAPI_CORE_EVIDENCE_DIR+x}" ]; then
    mkdir "$tmp/evidence"
    cp "$tmp/openapi.json" "$tmp/evidence/openapi.json"
    for status in 201 422; do
        case $status in
            201) body='{"title":"Printer jam"}'; media=application/json ;;
            422) body='{"title":42}'; media=application/problem+json ;;
        esac
        curl --silent --show-error --max-time 5 --http1.1 \
            -D "$tmp/evidence/$status.headers" -o "$tmp/evidence/$status.body" \
            -H 'Content-Type: application/json' -H 'X-Tenant: demo' \
            --data-binary "$body" "http://127.0.0.1:$port/tickets/42?priority=2"
        # Validate the raw status and singleton contract headers before replacing
        # the request ID. Date is transport metadata, retained in raw headers but
        # excluded from the comparison; all other header and body bytes remain.
        /usr/bin/perl - "$tmp/evidence/$status.headers" "$tmp/evidence/$status.body" "$status" "$media" <<'PERL'
use strict;
use warnings;
my ($headers, $body, $status, $media) = @ARGV;
open my $h, '<:raw', $headers or die $!;
local $/;
my $wire = <$h>;
$wire =~ /\AHTTP\/1\.[01] \Q$status\E [^\r\n]*\r\n/ or die "Invalid response status\n";
my @ids = $wire =~ /^X-Request-Id:[ \t]*([^\r\n]*)\r$/gim;
my @types = $wire =~ /^Content-Type:[ \t]*([^\r\n]*)\r$/gim;
@ids == 1 && $ids[0] =~ /\A[0-9a-f]{32}\z/ or die "Invalid request ID header\n";
@types == 1 && $types[0] eq $media or die "Invalid content type\n";
open my $b, '<:raw', $body or die $!;
my $raw = <$b>;
defined($raw) && length($raw) or die "Empty response body\n";
open my $out, '>:raw', "$headers.normalized" or die $!;
$wire =~ s/(\AX-Request-Id:|^X-Request-Id:)([ \t]*)\Q$ids[0]\E\r$/$1$2<request-id>\r/im
    or die "Cannot normalize request ID header\n";
$wire =~ s/^Date:[^\r\n]*\r\n//gim;
print {$out} $wire or die $!;
PERL
        if [ "$status" = 422 ]; then
            id=$(awk 'BEGIN { IGNORECASE=1 } tolower($1) == "x-request-id:" { sub("\r$", "", $2); print $2 }' "$tmp/evidence/$status.headers")
            jq -e --arg id "$id" '.status == 422 and .requestId == $id' "$tmp/evidence/$status.body" >/dev/null
            REQUEST_ID="$id" /usr/bin/perl -0777 -pe '
                s/("requestId"\s*:\s*")\Q$ENV{REQUEST_ID}\E(")/$1<request-id>$2/
                    or die "Cannot normalize body request ID\n";
            ' < "$tmp/evidence/$status.body" > "$tmp/evidence/$status.body.normalized"
        else
            jq -e '.id == 42 and .priority == 2 and .title == "Printer jam" and .tenant == "demo"' "$tmp/evidence/$status.body" >/dev/null
            cp "$tmp/evidence/$status.body" "$tmp/evidence/$status.body.normalized"
        fi
    done
    {
        printf '%s\n' '=== openapi.json ==='
        cat "$tmp/evidence/openapi.json"
        for status in 201 422; do
            printf '\n=== %s headers ===\n' "$status"
            cat "$tmp/evidence/$status.headers.normalized"
            printf '\n=== %s body ===\n' "$status"
            cat "$tmp/evidence/$status.body.normalized"
        done
        printf '\n'
    } > "$tmp/evidence/comparison.txt"
    rm "$tmp/evidence/"*.normalized
fi
stop
if grep -q 'fixture-output-canary' "$tmp/typed.log" "$tmp/typed.out"; then
    echo 'Output canary leaked in listener log' >&2
    exit 1
fi
"$hello" >"$tmp/hello.out" 2>"$tmp/hello.log" & pid=$!
await_event 'Listening on http://127.0.0.1:[0-9][0-9]*' "$tmp/hello.log"
port=$(sed -n 's/.*Listening on http:\/\/127\.0\.0\.1:\([0-9][0-9]*\).*/\1/p' "$tmp/hello.log")
run_worker "$client" "$port"
stop
if [ "${BLOODAPI_CORE_EVIDENCE_DIR+x}" ]; then
    cp "$tmp/evidence/"* "$evidence/"
fi
echo 'PASS live core output redaction and Hello Ticket native client'
