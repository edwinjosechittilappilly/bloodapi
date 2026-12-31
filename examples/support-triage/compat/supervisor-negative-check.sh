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
