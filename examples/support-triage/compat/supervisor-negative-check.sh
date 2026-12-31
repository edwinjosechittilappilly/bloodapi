#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-supervisor-negative.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$tmp/registry"
status=0
/usr/bin/perl "$here/supervise.pl" --anchor 999999999 "$tmp/registry" > "$tmp/join.log" 2>&1 || status=$?
if [ "$status" -eq 0 ] || [ -n "$(find "$tmp/registry" -type p -print -quit)" ] || ! grep -q 'setpgid:' "$tmp/join.log"; then
    echo 'FAIL unsuccessful group join published an anchor' >&2
    cat "$tmp/join.log" >&2
    exit 1
fi
printf 'PASS failed group join: status=%s; no anchor published\n' "$status"
mkfifo "$tmp/registry/999999999.1"
BLOODAPI_GROUP_REGISTRY="$tmp/registry" BLOODAPI_SUPERVISOR_GRACE=0.1 \
    /usr/bin/perl "$here/supervise.pl" 0 /bin/sh -c :
rm "$tmp/registry/999999999.1"
printf 'PASS unavailable anchor for absent group: no cleanup failure\n'
status=0
BLOODAPI_GROUP_REGISTRY="$tmp/registry" BLOODAPI_SUPERVISOR_GRACE=0.1 \
    /usr/bin/perl "$here/supervise.pl" 1 /bin/sh -c '
        trap "" TERM
        /usr/bin/perl -MPOSIX=setsid -e '"'"'
            $SIG{TERM} = "IGNORE";
            setsid() >= 0 or die "setsid: $!";
            open my $ready, ">", $ARGV[0] or die $!;
            print $ready "$$\n";
            close $ready;
            sleep 120;
        '"'"' "$1/descendant" &
        while [ ! -s "$1/descendant" ]; do sleep .01; done
        printf "%s\n" "$$" > "$1/leader"
        mkfifo "$1/$$.1"
        wait
    ' sh "$tmp/registry" > "$tmp/closed.log" 2>&1 || status=$?
if [ "$status" -ne 1 ] || ! grep -q 'producer group anchor unavailable' "$tmp/closed.log" ||
    ! grep -q 'FAIL producer group .* survived anchor teardown' "$tmp/closed.log"; then
    echo 'FAIL closed anchor FIFO did not report failed cleanup' >&2
    cat "$tmp/closed.log" >&2
    exit 1
fi
leader=$(cat "$tmp/registry/leader")
descendant=$(cat "$tmp/registry/descendant")
for process in "$leader" "$descendant"; do
    if kill -0 "$process" 2>/dev/null; then
        echo "FAIL closed-FIFO descendant $process survived" >&2
        cat "$tmp/closed.log" >&2
        exit 1
    fi
done
printf 'PASS closed anchor FIFO: status=%s; direct child and separate-group descendant gone\n' "$status"
status=0
BLOODAPI_SUPERVISOR_GRACE=0.1 /usr/bin/perl "$here/supervise.pl" 1 /bin/sh -c '
    trap "" TERM
    /usr/bin/perl -MPOSIX=setsid -e '"'"'
        $SIG{TERM} = "IGNORE";
        setsid() >= 0 or die "setsid: $!";
        open my $ready, ">", $ARGV[0] or die $!;
        print $ready "$$\n";
        close $ready;
        sleep 120;
    '"'"' "$1/stubborn-descendant" &
    while [ ! -s "$1/stubborn-descendant" ]; do sleep .01; done
    printf "%s\n" "$$" > "$1/stubborn-leader"
    wait
' sh "$tmp" > "$tmp/stubborn.log" 2>&1 || status=$?
if [ "$status" -ne 142 ] || grep -Eq '^FAIL replay process group|^FAIL could not verify' "$tmp/stubborn.log"; then
    echo 'FAIL TERM-resistant replay did not tear down cleanly' >&2
    cat "$tmp/stubborn.log" >&2
    exit 1
fi
for process in "$(cat "$tmp/stubborn-leader")" "$(cat "$tmp/stubborn-descendant")"; do
    if ps -o stat= -p "$process" | awk '$1 !~ /^Z/ { found=1 } END { exit !found }'; then
        echo "FAIL TERM-resistant process $process survived" >&2
        exit 1
    fi
done
for pgid in "$(cat "$tmp/stubborn-leader")" "$(cat "$tmp/stubborn-descendant")"; do
    if ps -A -o pgid= -o stat= | awk -v group="$pgid" '$1 == group && $2 !~ /^Z/ { found=1 } END { exit !found }'; then
        echo "FAIL TERM-resistant process group $pgid survived" >&2
        exit 1
    fi
done
printf 'PASS TERM-resistant replay: status=%s; direct child and separate-group descendant gone\n' "$status"
mkdir "$tmp/bin"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/ps"
chmod +x "$tmp/bin/ps"
status=0
PATH="$tmp/bin:$PATH" BLOODAPI_SUPERVISOR_GRACE=0.1 /usr/bin/perl "$here/supervise.pl" 1 /bin/sh -c '
    printf "%s\n" "$$" > "$1/ps-failure-leader"
    trap "" TERM
    exec sleep 120
' sh "$tmp" > "$tmp/ps-failure.log" 2>&1 || status=$?
if [ "$status" -ne 1 ] || ! grep -q 'FAIL process observation:' "$tmp/ps-failure.log" ||
    ! grep -q 'detached descendants cannot be verified' "$tmp/ps-failure.log"; then
    echo 'FAIL unavailable process observations were not reported' >&2
    cat "$tmp/ps-failure.log" >&2
    exit 1
fi
process=$(cat "$tmp/ps-failure-leader")
if ps -o stat= -p "$process" | awk '$1 !~ /^Z/ { found=1 } END { exit !found }'; then
    echo "FAIL direct child $process survived unavailable process observations" >&2
    exit 1
fi
printf 'PASS unavailable process observations: status=%s; direct child stopped; detached descendants unconfirmed\n' "$status"
for output in open closed; do
    {
        printf '#!/bin/sh\n'
        if [ "$output" = closed ]; then printf 'exec 1>&-\n'; fi
        printf 'exec sleep 120\n'
    } > "$tmp/bin/ps"
    status=0
    PATH="$tmp/bin:$PATH" BLOODAPI_SUPERVISOR_GRACE=0.1 /usr/bin/perl "$here/supervise.pl" 1 /bin/sh -c '
        printf "%s\n" "$$" > "$1/ps-timeout-leader"
        trap "" TERM
        exec sleep 120
    ' sh "$tmp" > "$tmp/ps-timeout.log" 2>&1 || status=$?
    if [ "$status" -ne 1 ] || ! grep -q 'ps timed out after 2s' "$tmp/ps-timeout.log" ||
        ! grep -q 'detached descendants cannot be verified' "$tmp/ps-timeout.log"; then
        echo "FAIL stalled process observer with $output stdout was not bounded and reported" >&2
        cat "$tmp/ps-timeout.log" >&2
        exit 1
    fi
    process=$(cat "$tmp/ps-timeout-leader")
    if ps -o stat= -p "$process" | awk '$1 !~ /^Z/ { found=1 } END { exit !found }'; then
        echo "FAIL direct child $process survived stalled process observation" >&2
        exit 1
    fi
    printf 'PASS stalled observer with %s stdout: bounded at 2s; direct child stopped; detached descendants unconfirmed\n' "$output"
done
