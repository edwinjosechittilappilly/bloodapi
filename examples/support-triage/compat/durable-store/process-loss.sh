#!/bin/sh
# Disposable pinned WAL process-loss witness; not a power-failure test.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
version=$(sed -n 's/^[[:space:]]*toolchain: "\([0-9][0-9.]*\)"[[:space:]]*$/\1/p' package.blood)
[ "$version" = 0.0.28 ] || { echo 'unexpected manifest toolchain' >&2; exit 1; }
case $("$BLOOD" --version) in "blood $version "| "blood $version "*) ;; *) echo "requires Blood $version" >&2; exit 1;; esac
umask 077
exec perl fault-supervisor.pl loss "$BLOOD"
