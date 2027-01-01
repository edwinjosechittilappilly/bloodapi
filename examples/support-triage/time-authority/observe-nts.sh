#!/bin/sh
set -eu

engine=${CONTAINER_ENGINE:-podman}
case "$engine" in podman|docker) ;; *) echo 'Use Podman or Docker' >&2; exit 2 ;; esac
case $(uname -m) in
    aarch64|arm64) digest=bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9 ;;
    amd64|x86_64) digest=cb2ab72283c78af8fa85467c0c60450763eb20d41d4be807c72af77d3eb34999 ;;
    *) echo 'Unsupported architecture' >&2; exit 2 ;;
esac
image="docker.io/library/redis@sha256:$digest"
printf 'Observer base: %s\n' "$image"
# The image supplies a pinned Debian userspace. Redis does not run in this
# container. No host namespace, mount, clock capability, or port is shared.
exec "$engine" run --rm -i --cap-drop=SYS_TIME --entrypoint /bin/sh "$image" -eu <<'SH'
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
# `sources` flags unreached or outdated peers; `authdata` independently
# reports NTS mode and usable cookies. Only the two configured servers exist.
awk 'NR > 2 && /^\^/ && $5 ~ /^[0-7]+$/ && $5+0 > 0 && $6 ~ /^[0-9]+$/ && $6 <= 20 { n++ } END { exit n != 2 }' /tmp/sources
awk 'NR > 2 && $2 == "NTS" && $8 == 0 && $9 > 0 { n++ } END { exit n != 2 }' /tmp/authdata
printf 'PASS: two fresh authenticated NTS observations; no admission, holdover, or production clock guarantee\n'
SH
