#!/bin/sh
set -eu

case $(uname -m) in
    aarch64|arm64) digest=bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9 ;;
    amd64|x86_64) digest=cb2ab72283c78af8fa85467c0c60450763eb20d41d4be807c72af77d3eb34999 ;;
    *) echo 'Unsupported architecture' >&2; exit 2 ;;
esac
image="docker.io/library/redis@sha256:$digest"
case "$#:${1-}" in
    1:--image) printf '%s\n' "$image"; exit 0 ;;
    0:) ;;
    *) printf 'Usage: sh %s [--image]\n' "$0" >&2; exit 2 ;;
esac
printf 'Observer base: %s\n' "$image"
# Start from a cached image and bound everything executed in the container,
# including package download. No host mount, clock capability, or exposed port.
exec podman run --pull=never --timeout=150 --rm -i --cap-drop=SYS_TIME \
    --entrypoint /bin/sh "$image" -eu <<'SH'
export LC_ALL=C
printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d
chmod 755 /usr/sbin/policy-rc.d
export DEBIAN_FRONTEND=noninteractive
apt-get -o Acquire::Retries=0 -o Acquire::http::Timeout=12 update -qq
if ! apt-get -o Acquire::Retries=0 -o Acquire::http::Timeout=12 install -qq --no-install-recommends \
    chrony=4.6.1-3+deb13u2 ca-certificates=20250419+deb13u1 >/tmp/packages.log 2>&1; then
    cat /tmp/packages.log >&2
    exit 1
fi
dpkg-query -W chrony ca-certificates
install -d -m 0750 -o _chrony -g _chrony /run/chrony
cat >/tmp/nts-only.conf <<'CONF'
server time.cloudflare.com nts iburst minpoll 4
server nts.netnod.se nts iburst minpoll 4
minsources 2
authselectmode require
port 0
cmdport 0
bindcmdaddress /run/chrony/chronyd.sock
pidfile /run/chrony/chronyd.pid
CONF
chronyd -x -d -f /tmp/nts-only.conf >/tmp/chrony.log 2>&1 &
observer=$!
trap 'kill "$observer" 2>/dev/null || :' EXIT
trap 'exit 1' HUP INT TERM
socket=/run/chrony/chronyd.sock
checks=0
until [ -S "$socket" ]; do
    checks=$((checks + 1))
    if [ "$checks" -ge 20 ]; then cat /tmp/chrony.log >&2; exit 1; fi
    sleep 0.2
done
status=0
chronyc -h "$socket" waitsync 80 0.5 250 1 >/tmp/waitsync.log 2>&1 || status=$?
chronyc -h "$socket" -n tracking > /tmp/tracking
chronyc -h "$socket" -n sources > /tmp/sources
chronyc -h "$socket" -n authdata > /tmp/authdata
cat /tmp/tracking /tmp/sources /tmp/authdata
if [ "$status" -ne 0 ]; then tail -n 5 /tmp/waitsync.log >&2; exit "$status"; fi
# Check the printed tracking report, not just the earlier waitsync result.
# Match fresh selectable peers to NTS auth rows by address.
if ! awk '
    FILENAME == "/tmp/tracking" {
        if ($1 == "System" && $2 == "time" && $4 ~ /^[0-9]+[.][0-9]+$/ && $4 <= 0.5) correction++
        if ($1 == "Skew" && $3 ~ /^[0-9]+[.][0-9]+$/ && $3 <= 250) skew++
        if ($1 == "Leap" && $2 == "status" && $4 == "Normal") leap++
    }
    FILENAME == "/tmp/sources" && FNR > 2 && $1 ~ /^\^[*+-]$/ &&
        $5 ~ /^[0-7]+$/ && $5+0 > 0 && $6 ~ /^[0-9]+$/ && $6 <= 20 {
        if ($1 == "^*") selected++
        recent[$2]++
        usable++
    }
    FILENAME == "/tmp/authdata" && FNR > 2 && recent[$1] == 1 &&
        $2 == "NTS" && $8 == "0" && $9 ~ /^[0-9]+$/ && $9 > 0 {
        if (++authenticated[$1] == 1) verified++
    }
    END { exit !(correction == 1 && skew == 1 && leap == 1 && selected == 1 && usable == 2 && verified == 2) }
' /tmp/tracking /tmp/sources /tmp/authdata; then
    printf 'No current in-bounds quorum of two NTS sources\n' >&2
    exit 1
fi
printf 'PASS: two fresh authenticated NTS observations; no admission, holdover, or production clock guarantee\n'
SH
