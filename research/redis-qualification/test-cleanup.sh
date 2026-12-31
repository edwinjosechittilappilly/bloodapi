#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
testdir=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-cleanup-test.XXXXXXXX")
trap 'rm -rf "$testdir"' 0
trap 'exit 1' HUP INT TERM

cat > "$testdir/blood" <<'EOF'
#!/bin/sh
[ "$1" = --version ] && { echo 'blood 0.0.25 test'; exit 0; }
exit 44
EOF
cat > "$testdir/engine" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_DIR/log"
case "$1" in
    ps)
        [ "$2" = -aq ] && [ "$3" = --filter ] || exit 90
        case "$4" in label=bloodapi.redis-proof=bloodapi-redis-proof.*) ;; *) exit 91;; esac
        if [ -f "$TEST_DIR/created" ]; then
            [ "$SCENARIO" != lookup-failure ] || { echo 'lookup failed' >&2; exit 45; }
            echo created-1
        elif [ "$SCENARIO" = preexisting ]; then
            echo unrelated
        fi
        ;;
    run)
        touch "$TEST_DIR/created"
        if [ "$SCENARIO" = signal ]; then kill -TERM "$PPID"; exit 0; fi
        echo 'start failed after creation' >&2
        exit 42
        ;;
    rm)
        [ "$*" = 'rm -f -v created-1' ] || exit 92
        if [ "$SCENARIO" = removal-failure ]; then echo 'removal failed' >&2; exit 46; fi
        rm "$TEST_DIR/created"
        ;;
    *) exit 93;;
esac
EOF
chmod +x "$testdir/blood" "$testdir/engine"
for scenario in partial removal-failure lookup-failure preexisting signal; do
    rm -f "$testdir/created" "$testdir/log"
    status=0
    TEST_DIR="$testdir" SCENARIO="$scenario" BLOOD="$testdir/blood" CONTAINER_ENGINE="$testdir/engine" \
        "$here/run.sh" > "$testdir/out" 2>&1 || status=$?
    case "$scenario" in
        partial) [ "$status" -eq 42 ] && [ ! -f "$testdir/created" ] && grep -q 'start failed after creation' "$testdir/out" ;;
        removal-failure) [ "$status" -eq 42 ] && grep -q 'removal failed' "$testdir/out" && grep -q 'Failed to remove Redis fixture' "$testdir/out" ;;
        lookup-failure) [ "$status" -eq 42 ] && grep -q 'lookup failed' "$testdir/out" && grep -q 'Failed to find Redis fixtures' "$testdir/out" ;;
        preexisting) [ "$status" -eq 1 ] && ! grep -q '^rm ' "$testdir/log" && ! grep -q '^run ' "$testdir/log" ;;
        signal) [ "$status" -eq 1 ] && [ ! -f "$testdir/created" ] ;;
    esac || { printf 'Cleanup regression failed: %s (status %s)\n' "$scenario" "$status" >&2; cat "$testdir/out" >&2; exit 1; }
done

# Exercise the runner's actual exit trap with a successful primary result.
sed -n '/^cleanup() {/,/^}/p' "$here/run.sh" > "$testdir/cleanup"
touch "$testdir/created"
status=0
(
    TEST_DIR=$testdir SCENARIO=removal-failure
    export TEST_DIR SCENARIO
    engine=$testdir/engine label=bloodapi.redis-proof=bloodapi-redis-proof.test owned=1 a= b=
    tmp=$(mktemp -d "$testdir/trap.XXXXXXXX")
    . "$testdir/cleanup"
    trap cleanup 0
    exit 0
) > "$testdir/out" 2>&1 || status=$?
[ "$status" -eq 1 ] && grep -q 'Failed to remove Redis fixture' "$testdir/out" || {
    printf 'Cleanup failure did not fail successful primary result\n' >&2
    exit 1
}
printf 'Redis fixture cleanup regressions passed\n'
