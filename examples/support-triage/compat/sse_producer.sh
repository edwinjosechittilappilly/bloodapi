#!/bin/sh
# Research-only pinned public SSE head and bounded producer proof.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-sse-producer.XXXXXXXX")
server= proxy= client= anchor= anchor_fifo=
registry=${BLOODAPI_GROUP_REGISTRY:-"$d/groups"}
mkdir -p "$registry"
stop_child() {
    kill "$1" 2>/dev/null || :
    tries=0
    while kill -0 "$1" 2>/dev/null && [ "$tries" -lt 40 ]; do
        tries=$((tries + 1)); sleep .05
    done
    if kill -0 "$1" 2>/dev/null; then kill -KILL "$1" 2>/dev/null || :; fi
    wait "$1" 2>/dev/null || :
}
wait_child() {
    tries=0
    while kill -0 "$1" 2>/dev/null && [ "$tries" -lt 100 ]; do
        tries=$((tries + 1)); sleep .05
    done
    if kill -0 "$1" 2>/dev/null; then stop_child "$1"; return 1; fi
    wait "$1"
}
progress_complete() {
    awk 'BEGIN { state=0; found=0 }
        state==0 && $0=="event: progress" { state=1; next }
        state==1 && $0=="id: 1" { state=2; next }
        state==2 && $0=="data: working" { state=3; next }
        state==3 && $0=="" { found=1; exit }
        { state=0 }
        END { exit !found }' "$1"
}
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$anchor" ]; then
        /usr/bin/perl ./supervise.pl --release "$anchor_fifo" K || kill -KILL "$anchor" 2>/dev/null || :
        wait "$anchor" 2>/dev/null || :
        rm -f "$anchor_fifo"
        anchor=
    fi
    for pid in "$client" "$proxy" "$server"; do
        if [ -n "$pid" ]; then stop_child "$pid"; fi
    done
    rm -rf "$d"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
printf 'event: progress\nid: 1\ndata: working\n' >"$d/partial"
if progress_complete "$d/partial"; then echo 'partial frame accepted' >&2; exit 1; fi
sleep .1
printf '\n' >>"$d/partial"
progress_complete "$d/partial" || { echo 'complete frame rejected' >&2; exit 1; }
echo 'PASS partial-frame: delimiter required after delayed data line'
version=$("$BLOOD" --version)
pin=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9.]*\)"[[:space:]]*$/\1/p' ../../../workspace.blood)
case "$version" in "blood $pin"|"blood $pin "*) ;; *) echo "expected Blood workspace pin $pin" >&2; exit 1 ;; esac
printf '%s; %s %s; %s\n' "$version" "$(uname -s)" "$(uname -m)" "$(nginx -v 2>&1)"
hold_orphan=0
case "$#:${1-}" in
    1:--held-orphan) hold_orphan=1 ;;
    0:)
        observer="$d/observer"
        "$BLOOD" --frozen build triage_stream_native.main -o "$observer"
        ;;
    1:*) observer=$1 ;;
    *) echo "Usage: sh $0 [compiled-stream-observer|--held-orphan]" >&2; exit 2 ;;
esac
"$BLOOD" --frozen build triage_sse_producer.main -o "$d/listener"
start_server() {
    : >"$d/server.err"
    "$d/listener" >"$d/server.out" 2>"$d/server.err" & server=$!
    n=0
    while ! grep -q '^PORT [0-9][0-9]*$' "$d/server.err"; do
        kill -0 "$server" 2>/dev/null || { cat "$d/server.err" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'listener timed out' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    upstream=$(sed -n 's/^PORT \([0-9][0-9]*\)$/\1/p' "$d/server.err" | head -n 1)
}
start_proxy() {
    port=$("$observer" free-port 2>&1)
    cat >"$d/nginx.conf" <<EOF
pid $d/nginx.pid;
error_log $d/error.log notice;
events { worker_connections 64; }
http { access_log off;
client_body_temp_path $d/client_body;
proxy_temp_path $d/proxy;
fastcgi_temp_path $d/fastcgi;
uwsgi_temp_path $d/uwsgi;
scgi_temp_path $d/scgi;
server { listen 127.0.0.1:$port;
location / { proxy_pass http://127.0.0.1:$upstream; proxy_http_version 1.1;
proxy_buffering off; proxy_read_timeout 60s; send_timeout 60s; } } }
EOF
    nginx -p "$d/" -c "$d/nginx.conf" -g 'daemon off;' >"$d/nginx.out" 2>&1 & proxy=$!
    n=0
    while :; do
        kill -0 "$proxy" 2>/dev/null || { cat "$d/nginx.out" "$d/error.log" >&2; exit 1; }
        if [ -f "$d/nginx.pid" ] && [ "$(cat "$d/nginx.pid")" = "$proxy" ] &&
            lsof -nP -a -p "$proxy" -iTCP@127.0.0.1:"$port" -sTCP:LISTEN 2>/dev/null | grep -q '(LISTEN)'; then break; fi
        [ "$n" -lt 100 ] || { echo 'nginx timed out' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
}
start_stream() {
    : >"$d/headers"; : >"$d/body"
    curl -q --noproxy '*' -sS -N --max-time "${2:-8}" -D "$d/headers" "http://127.0.0.1:$port/${1:-events}" >"$d/body" 2>"$d/curl.err" & client=$!
    n=0
    while ! progress_complete "$d/body"; do
        kill -0 "$client" 2>/dev/null || { cat "$d/headers" "$d/body" "$d/curl.err" "$d/server.err" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'progress did not flush' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    grep -Eq '^HTTP/[0-9.]+ 200 ' "$d/headers"
    tr -d '\r' <"$d/headers" | grep -iq '^content-type: *text/event-stream$'
    awk 'BEGIN { n=0 } { sub(/\r$/, ""); if (tolower($0) ~ /^cache-control:/) { n++; value=tolower($0); sub(/^cache-control:[[:space:]]*/, "", value) } } END { exit !(n == 1 && value == "no-store") }' "$d/headers"
    [ "$(curl -q --noproxy '*' -sS --max-time 2 -o "$d/occupied" -w '%{http_code}' "http://127.0.0.1:$port/status")" = 409 ]
    [ "$(cat "$d/occupied")" = occupied ]
}
producer_pids() {
    producer_line=$(sed -n 's/^PRODUCER wrapper=\([0-9][0-9]*\) READY \([0-9][0-9]*\)$/\1 \2/p' "$d/server.err" | tail -n 1)
    wrapper=${producer_line%% *}
    worker=${producer_line#* }
    case "$wrapper:$worker" in *[!0-9:]*|:*) echo 'missing producer process IDs' >&2; exit 1 ;; esac
    [ "$wrapper" != "$worker" ] || { echo 'missing worker process ID' >&2; exit 1; }
}
register_producer() {
    /usr/bin/perl ./supervise.pl --anchor "$wrapper" "$registry" & anchor=$!
    anchor_fifo=$registry/$wrapper.$anchor
    n=0
    until [ -p "$anchor_fifo" ]; do
        kill -0 "$anchor" 2>/dev/null || { echo 'producer group anchor exited' >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'producer group registration timed out' >&2; exit 1; }
        n=$((n+1)); sleep .01
    done
}
producer_gone() {
    n=0
    while kill -0 "$worker" 2>/dev/null || kill -0 "$wrapper" 2>/dev/null ||
        ps -A -o pid= -o pgid= | awk -v group="$wrapper" -v anchor="${anchor:-0}" '$2 == group && $1 != anchor { found=1 } END { exit !found }'; do
        [ "$n" -lt 160 ] || { echo 'producer process group survived' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    if [ -n "$anchor" ]; then
        /usr/bin/perl ./supervise.pl --release "$anchor_fifo" Q || kill -KILL "$anchor" 2>/dev/null || :
        wait "$anchor" 2>/dev/null || :
        rm -f "$anchor_fifo"
        anchor= anchor_fifo=
    fi
}
check_slot() {
    n=0
    while :; do
        status=$(curl -q --noproxy '*' -sS --max-time 2 -o "$d/status" -w '%{http_code}' "http://127.0.0.1:$port/status")
        [ "$status" = 200 ] && [ "$(cat "$d/status")" = available ] && break
        [ "$status" = 409 ] || { echo "unexpected status $status" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'slot not released' >&2; exit 1; }
        n=$((n+1)); sleep .05
    done
    tail -n 1 "$d/server.err" | grep -qx 'SLOT available'
}
interrupt_after_stop() {
    start_server
    if [ "$mode" = nginx ]; then start_proxy; else port=$upstream; fi
    if [ "$hold_orphan" = 1 ]; then
        # The enclosing 75s replay owns cancellation during enrollment.
        start_stream events-held-orphan 120
    else
        start_stream events-stubborn
    fi
    producer_pids
    if [ "$hold_orphan" = 1 ]; then register_producer; fi
    stop_child "$client"; client=
    n=0
    while ! grep -qx 'PRODUCER stop stalled' "$d/server.err"; do
        kill -0 "$server" 2>/dev/null || { cat "$d/server.err" >&2; exit 1; }
        [ "$n" -lt 100 ] || { echo 'stubborn stop did not start' >&2; exit 1; }
        n=$((n+1)); sleep .01
    done
    if [ "$hold_orphan" != 1 ]; then register_producer; fi
    listener=$server
    kill "$server"
    wait_child "$server" 2>/dev/null || :; server=
    printf 'OBSERVED stalled producer after listener exit: listener=%s group=%s worker=%s scratch=%s\n' "$listener" "$wrapper" "$worker" "${BLOODAPI_INGRESS_DIR:-none}"
    # The cancellation observer signals this replay after observing the orphan.
    # Hold the case boundary until cancellation arrives.
    if [ "$hold_orphan" = 1 ]; then
        while :; do sleep 1; done
    fi
    producer_gone
    if [ -n "$proxy" ]; then stop_child "$proxy"; proxy=; fi
    echo "PASS $mode stubborn interrupt-after-stop: finite stall ended and worker was reaped"
}
if [ "$hold_orphan" = 1 ]; then
    mode=direct
    interrupt_after_stop
    exit 1
fi
for mode in direct nginx; do
    start_server
    if [ "$mode" = nginx ]; then start_proxy; else port=$upstream; fi
    for action in complete error; do
        start_stream
        curl -q --noproxy '*' -fsS --max-time 2 "http://127.0.0.1:$port/$action" >"$d/control"
        [ "$(cat "$d/control")" = accepted ]
        wait_child "$client" || { client=; echo 'terminal stream failed or timed out' >&2; exit 1; }; client=
        if [ "$action" = complete ]; then event=completed; data=validated; else event=error; data=producer_failed; fi
        printf 'event: progress\nid: 1\ndata: working\n\nevent: %s\nid: 2\ndata: %s\n\n' "$event" "$data" >"$d/expected"
        cmp "$d/expected" "$d/body"
        check_slot
        echo "PASS $mode $action: no-store, progress, explicit terminal and EOF"
    done
    start_stream
    stop_child "$client"; client=
    check_slot
    tail -n 2 "$d/server.err" >"$d/log-tail"
    printf 'PRODUCER cancel joined\nSLOT available\n' >"$d/log-expected"
    cmp "$d/log-expected" "$d/log-tail"
    echo "PASS $mode disconnect: producer acknowledged stop and joined before slot became available"
    start_stream
    producer_pids
    kill -0 "$wrapper"; kill -0 "$worker"
    # Exceed the former five-second command budget while the actual worker remains alive.
    sleep 5.5
    kill -0 "$wrapper"; kill -0 "$worker"
    stop_child "$client"; client=
    check_slot
    tail -n 2 "$d/server.err" >"$d/log-tail"
    cmp "$d/log-expected" "$d/log-tail"
    producer_gone
    echo "PASS $mode delayed-disconnect: worker alive past 5s, stopped and joined before slot release"
    start_stream
    curl -q --noproxy '*' -fsS --max-time 2 "http://127.0.0.1:$port/drain" >"$d/control"
    [ "$(cat "$d/control")" = draining ]
    wait_child "$client" || { client=; echo 'drain stream failed or timed out' >&2; exit 1; }; client=
    printf 'event: progress\nid: 1\ndata: working\n\n' >"$d/expected"
    cmp "$d/expected" "$d/body"
    wait_child "$server" || { server=; echo 'listener failed or timed out' >&2; exit 1; }; server=
    tail -n 2 "$d/server.err" >"$d/log-tail"
    cmp "$d/log-expected" "$d/log-tail"
    echo "PASS $mode drain: producer joined; EOF without terminal is incomplete"
    if [ -n "$proxy" ]; then stop_child "$proxy"; proxy=; fi

    # A deliberately uncooperative wrapper forces the bounded group-abort path.
    start_server
    if [ "$mode" = nginx ]; then start_proxy; else port=$upstream; fi
    start_stream events-stubborn
    producer_pids
    kill -0 "$wrapper"; kill -0 "$worker"
    stop_child "$client"; client=
    if wait_child "$server"; then server=; echo 'stubborn producer unexpectedly succeeded' >&2; exit 1; fi
    server=
    producer_gone
    grep -qx 'listener error' "$d/server.err"
    if grep -qx 'SLOT available' "$d/server.err"; then echo 'failed producer released slot' >&2; exit 1; fi
    if [ -n "$proxy" ]; then stop_child "$proxy"; proxy=; fi
    echo "PASS $mode forced-abort: stubborn wrapper and worker exited; no slot released"

    # EOF before a stop request must skip the deliberately stalled path.
    start_server
    if [ "$mode" = nginx ]; then start_proxy; else port=$upstream; fi
    start_stream events-stubborn
    producer_pids
    kill "$server"
    wait_child "$server" 2>/dev/null || :; server=
    producer_gone
    stop_child "$client"; client=
    if [ -n "$proxy" ]; then stop_child "$proxy"; proxy=; fi
    echo "PASS $mode stubborn interrupt-before-stop: EOF stopped wrapper and worker"

    # Once stop is read, kill the listener while the worker is stalled.
    interrupt_after_stop

    # Kill only the listener: producer stdin EOF must stop and reap its worker.
    start_server
    if [ "$mode" = nginx ]; then start_proxy; else port=$upstream; fi
    start_stream
    producer_pids
    kill "$server"
    wait_child "$server" 2>/dev/null || :; server=
    producer_gone
    stop_child "$client"; client=
    if [ -n "$proxy" ]; then stop_child "$proxy"; proxy=; fi
    echo "PASS $mode interrupt: listener-only TERM stopped producer wrapper and worker"
done
