#!/bin/sh
# Disposable pinned WAL witness; stale commit is an observation, not a pass condition.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
BLOOD=${BLOOD:-blood}
case $("$BLOOD" --version) in 'blood 0.0.25 '*) ;; *) echo 'requires Blood 0.0.25' >&2; exit 1;; esac
umask 077
exec perl fault-supervisor.pl pause "$BLOOD"
