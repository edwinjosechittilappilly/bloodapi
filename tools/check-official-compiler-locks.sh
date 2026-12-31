#!/bin/sh
# Check the 0.0.26 upstream authority in each generated Blood package lock.
set -eu
[ "$#" -gt 0 ] || { echo 'usage: check-official-compiler-locks.sh LOCK [LOCK ...]' >&2; exit 2; }
for lock do
    [ -f "$lock" ] || { printf 'official compiler locks: missing %s\n' "$lock" >&2; exit 1; }
    awk '
    BEGIN {
        official="https://github.com/anomalyco/blood.git"
        revision="5e39bf1df33b6f948a10ad29dc8060682bf0233d"
        tag="refs/tags/v0.0.26"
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
        inside=1; url=""; commit=""; ref=""; version=""
        nu=nc=nr=nv=seen_official=0
        next
    }
    /^    }$/ {
        if (!inside) { bad=1; next }
        if (seen_official) {
            count++
            if (url!=official || nu!=1 || nc!=1 || nv!=1 || version=="" || commit!=revision || nr>1 || (nr==1 && ref!=tag)) bad=1
            if (nr==1 && ref==tag) tagged++
        }
        inside=0
        next
    }
    /^  ]$/ { if (inside || closed++) bad=1; next }
    /^}$/ { if (inside || closed!=1 || end++) bad=1; next }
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
        if (root!=1 || deps!=1 || closed!=1 || end!=1 || inside || count<1 || tagged<1 || bad) {
            print "official compiler locks: invalid 0.0.26 authority in " FILENAME > "/dev/stderr"
            exit 1
        }
        printf "verified 0.0.26 official authority in %s (%d dependencies)\n", FILENAME, count
    }
    ' "$lock" || exit 1
done
