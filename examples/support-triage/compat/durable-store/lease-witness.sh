#!/bin/sh
# Native bound-statement lease witness in a disposable database.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
d=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-lease-witness.XXXXXXXX")
trap 'rm -rf "$d"' EXIT
trap 'exit 1' HUP INT TERM
"$BLOOD" build --frozen durable_lease_witness.main -o "$d/proof"
"$d/proof" "$d/proof.db"
