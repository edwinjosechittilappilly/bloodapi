#!/bin/sh
# Run both qualification probes using the same built observer.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
listener=$1
observer=$2
status=0
printf '%s\n' '--- native stream wire ---'
sh stream_native.sh "$listener" "$observer" || status=1
printf '%s\n' '--- native stream producer ---'
sh sse_producer.sh "$observer" || status=1
exit "$status"
