#!/bin/sh
set -eu
cd "$(dirname "$0")"
BLOOD=${BLOOD:-blood}
mode=${1:-wire}
case "$mode" in wire|crash) ;; *) exit 2 ;; esac
[ "$(node --version)" = v26.13.1 ]
[ "$(npm --version)" = 11.20.0 ]
case $(uname -s) in Linux) tmp=/tmp ;; Darwin) tmp=/private/tmp ;; *) exit 2 ;; esac
umask 077
d=$(mktemp -d "$tmp/bap-inbox-XXXXXXXX")
trap 'rm -rf "$d" "$d-restore" "$d-standby" "$d-crash-pre" "$d-crash-post" "$d-retention"' EXIT
trap 'exit 1' HUP INT TERM
root=$(CDPATH= cd -- ../../../.. && pwd)
package=examples/support-triage/webhook-inbox
scratch="$d/workspace"
mkdir -p "$scratch/$package/qualification" "$scratch/$package/store"
cp "$root/package.blood" "$scratch/package.blood"
cp -R "$root/src" "$scratch/src"
cp workspace.fixture "$scratch/workspace.blood"
cp package.lock "$scratch/package.lock"
cp package.blood listener.blood "$scratch/$package/qualification/"
cp ../store/package.blood ../store/main.blood "$scratch/$package/store/"
if [ "$mode" = crash ]; then
    node instrument-crash.cjs "$scratch/$package"
fi
(
    cd "$scratch"
    "$BLOOD" --frozen pkg fetch
    "$BLOOD" --frozen build webhook_inbox_wire.main -o "$d/listener"
)
cmp package.lock "$scratch/package.lock"
mkdir "$d/store-build"
cp ../store/package.blood ../store/package.lock ../store/main.blood "$d/store-build/"
(
    cd "$d/store-build"
    "$BLOOD" --frozen pkg fetch
    "$BLOOD" --frozen build webhook_inbox_store.main -o "$d/store"
)
cmp ../store/package.lock "$d/store-build/package.lock"
openssl req -new -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=127.0.0.1 -addext subjectAltName=IP:127.0.0.1 -keyout "$d/tls.key" -out "$d/tls.crt" >/dev/null 2>&1
mkdir "$d/gateway" "$d/recovery"
cp ../gateway/package.json ../gateway/package-lock.json ../gateway/*.cjs "$d/gateway/"
cp ../recovery/seal.cjs "$d/recovery/"
cd "$d/gateway"
npm ci --ignore-scripts --no-audit --no-fund
if [ "$mode" = crash ]; then
    INBOX_CRASH_DIR=$d node --test crash.test.cjs
else
    "$d/store" setup "$d/db" >/dev/null
    INBOX_WIRE_DIR=$d node --test verify.test.cjs wire.test.cjs restore.test.cjs retention.test.cjs
fi
