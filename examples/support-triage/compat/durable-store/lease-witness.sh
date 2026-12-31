#!/bin/sh
# Native bound-statement lease witness in a disposable database.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
case $("$BLOOD" --version) in 'blood 0.0.25 '*) ;; *) echo 'requires Blood 0.0.25' >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-lease-witness.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_lease_witness.main -o "$d/proof"
"$d/proof" "$d/proof.db"
