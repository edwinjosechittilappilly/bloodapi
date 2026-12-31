#!/bin/sh
# Interrupt the real stalled producer after its listener has been reaped.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
[ "$#" -eq 1 ] || { echo "Usage: sh $0 CANDIDATE_ARCHIVE" >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-producer-supervision.XXXXXXXX")
owner= timer=
cleanup() {
    trap - EXIT HUP INT TERM
    if [ -n "$owner" ]; then kill -TERM "$owner" 2>/dev/null || :; wait "$owner" 2>/dev/null || :; fi
    if [ -n "$timer" ]; then kill "$timer" 2>/dev/null || :; wait "$timer" 2>/dev/null || :; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$tmp/scratch"
mkfifo "$tmp/output"
TMPDIR="$tmp/scratch" sh "$here/qualify.sh" --archive "$1" --case stream_probe > "$tmp/output" 2>&1 & owner=$!
/usr/bin/perl -e 'sleep 120; kill "TERM", $ARGV[0]' "$owner" & timer=$!
listener= group= worker= scratch= groups= observed=0
own_group=$(ps -o pgid= -p $$ | tr -d ' ')
while IFS= read -r line; do
    case "$line" in
        'OBSERVED stalled producer after listener exit:'*)
            printf '%s\n' "$line"
            for field in $line; do
                case "$field" in
                    listener=*) listener=${field#listener=} ;;
                    group=*) group=${field#group=} ;;
                    worker=*) worker=${field#worker=} ;;
                    scratch=*) scratch=${field#scratch=} ;;
                esac
            done
            if [ -z "$listener" ] || [ -z "$group" ] || [ -z "$worker" ] || [ "$scratch" = none ] ||
                kill -0 "$listener" 2>/dev/null || ! kill -0 "$group" 2>/dev/null || ! kill -0 "$worker" 2>/dev/null; then
                echo 'FAIL expected an orphaned live producer' >&2
                break
            fi
            parent=$(ps -o ppid= -p "$group" | tr -d ' ')
            printf 'listener_gone=yes producer_alive=yes producer_parent=%s\n' "$parent"
            groups=$(ps -A -o pid= -o ppid= -o pgid= | awk -v root="$owner" -v own="$own_group" '
                { p[NR]=$1; parent[NR]=$2; group[NR]=$3 }
                END {
                    found[root]=1
                    for (n=0;n<NR;n++) for (i=1;i<=NR;i++) if (parent[i] in found) found[p[i]]=1
                    for (i=1;i<=NR;i++) if ((p[i] in found) && group[i]!=own) groups[group[i]]=1
                    for (id in groups) print id
                }')
            observed=1
            kill -TERM "$owner"
            ;;
    esac
done < "$tmp/output"
status=0
wait "$owner" || status=$?
owner=
kill "$timer" 2>/dev/null || :; wait "$timer" 2>/dev/null || :; timer=
[ "$observed" = 1 ] && [ "$status" -ne 0 ] || { echo 'FAIL cancellation did not reach the orphaned producer' >&2; exit 1; }
for process in "$group" "$worker"; do
    if kill -0 "$process" 2>/dev/null; then echo "FAIL producer process $process survived" >&2; exit 1; fi
done
for pgid in $groups "$group"; do
    if ps -A -o pgid= | awk -v group="$pgid" '$1 == group { found=1 } END { exit !found }'; then
        echo "FAIL process group $pgid survived" >&2; exit 1
    fi
done
[ ! -e "$scratch" ] || { echo 'FAIL short scratch survived' >&2; exit 1; }
[ -z "$(find "$tmp/scratch" -mindepth 1 -print -quit)" ] || { echo 'FAIL temporary scratch survived' >&2; exit 1; }
printf 'PASS cancelled orphaned producer: all groups gone; scratch removed\n'
