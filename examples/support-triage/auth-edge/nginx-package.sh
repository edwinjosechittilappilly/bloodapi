#!/bin/sh
# Ubuntu's published amd64 security package; download and verify without installation.
set -eu
if [ "$#" -ne 1 ]; then
    echo "Usage: sh $0 OUTPUT.deb" >&2
    exit 2
fi
url=https://security.ubuntu.com/ubuntu/pool/main/n/nginx/nginx_1.24.0-2ubuntu7.23_amd64.deb
expected=55446abb0bdac0866b0d0d8df09cdee2ebcd575e89b985531329bf19b89615d3
tmp=$1.tmp.$$
trap 'rm -f "$tmp"' EXIT HUP INT TERM
curl --fail --silent --show-error --location --max-time 60 "$url" -o "$tmp"
actual=$(openssl dgst -sha256 "$tmp")
actual=${actual##* }
if [ "$actual" != "$expected" ]; then
    echo 'Pinned nginx package digest mismatch' >&2
    exit 1
fi
mv "$tmp" "$1"
echo 'Verified Ubuntu nginx 1.24.0-2ubuntu7.23 amd64 package SHA-256'
