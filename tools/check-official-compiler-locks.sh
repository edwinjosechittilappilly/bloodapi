#!/bin/sh
# Check the pinned upstream authority in each generated Blood package lock.
set -eu
usage() { echo 'usage: check-official-compiler-locks.sh [--compiler VERSION] [--set http|docs] LOCK [LOCK ...]' >&2; exit 2; }
compiler=0.0.26
package_set=
if [ "${1-}" = --compiler ]; then
    [ "$#" -gt 2 ] || usage
    compiler=$2
    shift 2
fi
if [ "${1-}" = --set ]; then
    [ "$#" -gt 2 ] || usage
    case "$2" in http|docs) package_set=$2 ;; *) usage ;; esac
    shift 2
fi
[ "$#" -gt 0 ] || usage
case "$compiler" in
    0.0.25) revision=427981f4d5a53da52eaa1f70b75170bd23c2de46 ;;
    0.0.26) revision=5e39bf1df33b6f948a10ad29dc8060682bf0233d ;;
    0.0.28) revision=c3b7430d145ebedb7248e0b92a86780d14c8c211 ;;
    0.0.29) revision=e81cbcb1b714fe58b5f7105029795fb684385674 ;;
    0.0.30) revision=c28f09053cb2fdabfd3bd6ee6aa8222ad3614309 ;;
    *) usage ;;
esac
for lock do
    [ -f "$lock" ] || { printf 'official compiler locks: missing %s\n' "$lock" >&2; exit 1; }
    awk -v compiler="$compiler" -v revision="$revision" -v package_set="$package_set" '
    BEGIN {
        official="https://github.com/anomalyco/blood.git"
        tag="refs/tags/v" compiler
        if (package_set != "") {
            required["html"]=required["http"]=required["schedule"]=required["tls"]=required["tls.io"]=1
            required_count=5
            if (package_set=="docs") {
                required["ansi"]=required["md"]=1
                required_count=7
            }
        }
    }
    function value(line) {
        sub(/^[[:space:]]*[a-z]+: "/, "", line)
        sub(/"[[:space:]]*$/, "", line)
        return line
    }
    /^Lock \{$/ { if (NR!=1) bad=1; root++ ; next }
    /^  deps: \[$/ { if (root!=1 || deps++) bad=1; next }
    /^    LockedDep \{$/ {
        if (inside || !deps || closed) bad=1
        inside=1; url=""; commit=""; ref=""; version=""; name=""
        nu=nc=nr=nv=nn=seen_official=0
        next
    }
    /^    }$/ {
        if (!inside) { bad=1; next }
        if (seen_official) {
            count++
            if (url!=official || nu!=1 || nc!=1 || nv!=1 || version=="" || commit!=revision || nr>1 || (nr==1 && ref!=tag)) bad=1
            if (nr==1 && ref==tag) tagged++
            if (required_count && (nn!=1 || !(name in required) || locked[name]++)) bad=1
        } else if (required_count && (name in required)) bad=1
        inside=0
        next
    }
    /^  ]$/ { if (inside || closed++) bad=1; next }
    /^}$/ { if (inside || closed!=1 || end++) bad=1; next }
    required_count && inside && /^[[:space:]]*name: / {
        if ($0 !~ /^[[:space:]]*name: "[^"]+"[[:space:]]*$/) bad=1
        else { name=value($0); nn++ }
        next
    }
    inside && /^[[:space:]]*(url|commit|ref|version): / {
        if ($0 !~ /^[[:space:]]*(url|commit|ref|version): "[^"]+"[[:space:]]*$/) { bad=1; next }
        if ($0 ~ /^[[:space:]]*url:/) {
            url=value($0); nu++
            if (url ~ /github[.]com[:\/]anomalyco\/blood([.]git)?\/?$/) seen_official=1
        }
        else if ($0 ~ /^[[:space:]]*commit:/) { commit=value($0); nc++ }
        else if ($0 ~ /^[[:space:]]*ref:/) { ref=value($0); nr++ }
        else { version=value($0); nv++ }
        next
    }
    END {
        if (root!=1 || deps!=1 || closed!=1 || end!=1 || inside || count<1 || tagged<1 || (required_count && count!=required_count) || bad) {
            print "official compiler locks: invalid " compiler " authority in " FILENAME > "/dev/stderr"
            exit 1
        }
        printf "verified %s official authority in %s (%d dependencies)\n", compiler, FILENAME, count
    }
    ' "$lock" || exit 1
done
