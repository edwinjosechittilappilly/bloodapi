#!/bin/sh
set -eu
exec /bin/sh "$(dirname "$0")/wire.sh" crash
