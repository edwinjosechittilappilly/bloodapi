#!/bin/sh
# Interrupt the real stalled producer after its listener has been reaped.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
[ "$#" -eq 1 ] || { echo "Usage: sh $0 CANDIDATE_ARCHIVE" >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-producer-supervision.XXXXXXXX")
owner=
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ -n "$owner" ]; then kill -TERM "$owner" 2>/dev/null || :; wait "$owner" 2>/dev/null || :; fi
    if [ "$result" -ne 0 ] && [ -f "$tmp/runner.log" ]; then
        echo '--- last 60 runner output lines ---' >&2
        tail -n 60 "$tmp/runner.log" >&2
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$tmp/scratch"
: > "$tmp/runner.log"
env -u BLOOD_ARCHIVE BLOODAPI_HOLD_ORPHAN=1 TMPDIR="$tmp/scratch" \
    sh "$here/qualify.sh" --archive "$1" --case stream_probe > "$tmp/runner.log" 2>&1 & owner=$!
monitor_status=0
line=$(/usr/bin/perl -e '
    $SIG{ALRM} = sub { exit 124 };
    alarm 120;
    open my $log, "<", $ARGV[0] or die "open runner log: $!\n";
    while (1) {
        while (my $line = <$log>) {
            if ($line !~ /\n$/) { seek($log, -length($line), 1) or die "seek partial line: $!\n"; last }
            if ($line =~ /^OBSERVED stalled producer after listener exit:/) { print $line; exit 0 }
        }
        unless (kill(0, $ARGV[1])) {
            warn "runner monitor: kill(0, $ARGV[1]) failed: $! (errno " . (0 + $!) . ", log offset " . tell($log) . ")\n";
            exit 1;
        }
        seek($log, 0, 1) or die "seek runner log: $!\n";
        select undef, undef, undef, 0.05;
    }
' "$tmp/runner.log" "$owner") || monitor_status=$?
if [ "$monitor_status" -ne 0 ]; then
    kill -TERM "$owner" 2>/dev/null || :
    runner_status=0
    wait "$owner" || runner_status=$?
    owner=
    echo "FAIL cancellation did not reach the orphaned producer (monitor status $monitor_status; runner status $runner_status)" >&2
    exit 1
fi
printf '%s\n' "$line"
listener= group= worker= scratch=
for field in $line; do
    case "$field" in
        listener=*) listener=${field#listener=} ;;
        group=*) group=${field#group=} ;;
        worker=*) worker=${field#worker=} ;;
        scratch=*) scratch=${field#scratch=} ;;
    esac
done
if [ -z "$listener" ] || [ -z "$group" ] || [ -z "$worker" ] || [ -z "$scratch" ] || [ "$scratch" = none ] ||
    kill -0 "$listener" 2>/dev/null || ! kill -0 "$group" 2>/dev/null || ! kill -0 "$worker" 2>/dev/null; then
    echo 'FAIL expected an orphaned live producer' >&2
    exit 1
fi
parent=$(ps -o ppid= -p "$group" | tr -d ' ')
printf 'listener_gone=yes producer_alive=yes producer_parent=%s\n' "$parent"
own_group=$(ps -o pgid= -p $$ | tr -d ' ')
groups=$(ps -A -o pid= -o ppid= -o pgid= | awk -v root="$owner" -v own="$own_group" '
    { p[NR]=$1; parent[NR]=$2; group[NR]=$3 }
    END {
        found[root]=1
        for (n=0;n<NR;n++) for (i=1;i<=NR;i++) if (parent[i] in found) found[p[i]]=1
        for (i=1;i<=NR;i++) if ((p[i] in found) && group[i]!=own) groups[group[i]]=1
        for (id in groups) print id
    }')
kill -TERM "$owner"
status=0
wait "$owner" || status=$?
owner=
[ "$status" -eq 1 ] || { echo "FAIL unexpected cancellation status: $status" >&2; exit 1; }
if grep -Eq 'FAIL producer group .* survived anchor teardown|producer group anchor unavailable|FAIL process observation|FAIL detached descendants|FAIL replay process group|FAIL could not verify|FAIL supervisor could not reap' "$tmp/runner.log"; then
    echo 'FAIL supervisor did not confirm producer group cleanup' >&2
    exit 1
fi
if ! awk '
    /^OBSERVED stalled producer after listener exit:/ { interrupted=1; next }
    interrupted && /^PASS (direct|nginx) / { continued=1 }
    END { exit continued }
' "$tmp/runner.log"; then
    echo 'FAIL replay continued launching producer cases after cancellation' >&2
    exit 1
fi
for process in "$group" "$worker"; do
    if ps -o stat= -p "$process" | awk '$1 !~ /^Z/ { found=1 } END { exit !found }'; then
        echo "FAIL producer process $process survived" >&2; exit 1
    fi
done
for pgid in $groups "$group"; do
    if ps -A -o pgid= -o stat= | awk -v group="$pgid" '$1 == group && $2 !~ /^Z/ { found=1 } END { exit !found }'; then
        echo "FAIL process group $pgid survived" >&2; exit 1
    fi
done
[ ! -e "$scratch" ] || { echo 'FAIL short scratch survived' >&2; exit 1; }
[ -z "$(find "$tmp/scratch" -mindepth 1 -print -quit)" ] || { echo 'FAIL temporary scratch survived' >&2; exit 1; }
printf 'PASS cancelled orphaned producer: status=1; no live processes in captured groups; scratch removed\n'
