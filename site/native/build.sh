#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 OUTPUT_DIRECTORY" >&2
    exit 2
fi
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(CDPATH= cd -- "$here/../.." && pwd)
mkdir -p "$1"
out=$(CDPATH= cd -- "$1" && pwd)
for entry in "$out"/* "$out"/.[!.]* "$out"/..?*; do
    if [ -e "$entry" ] || [ -L "$entry" ]; then
        echo "Output directory must be empty: $out" >&2
        exit 1
    fi
done
scratch=$(mktemp -d "${TMPDIR:-/tmp}/bloodapi-site.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM
blood=${BLOOD:-blood}
(cd "$here" && "$blood" --frozen build bloodapi_docs.main -o "$scratch/render")
mkdir -p "$scratch/fragments" "$out/bloodapi/assets"
cp -R "$root/docs/assets/." "$out/bloodapi/assets/"

while IFS='|' read -r section title source route || [ -n "$source" ]; do
    mkdir -p "$scratch/fragments/$(dirname "$source")"
    "$scratch/render" "$root/$source" > "$scratch/fragments/$source.html"
done < "$here/catalog.txt"

navigation() {
    previous=''
    while IFS='|' read -r navsection navtitle navsource navroute || [ -n "$navsource" ]; do
        if [ "$navsection" != "$previous" ]; then
            [ -z "$previous" ] || printf '%s\n' '</ul>'
            printf '<h2>%s</h2><ul>\n' "$navsection"
            previous=$navsection
        fi
        current=''
        [ "$source" != "$navsource" ] || current=' aria-current="page"'
        printf '<li><a href="/bloodapi/%s%s"%s>%s</a></li>\n' "$navroute" "${navroute:+/}" "$current" "$navtitle"
    done < "$here/catalog.txt"
    printf '%s\n' '</ul>'
}

while IFS='|' read -r section title source route || [ -n "$source" ]; do
    page="$out/bloodapi${route:+/$route}"
    mkdir -p "$page"
    {
        printf '%s\n' '<!doctype html>' '<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
        printf '<title>%s · BloodAPI</title>\n' "$title"
        printf '%s\n' '<link rel="icon" href="/bloodapi/assets/bloodapi-mark.svg"><link rel="stylesheet" href="/bloodapi/assets/native.css"></head><body>'
        printf '%s\n' '<a class="skip" href="#content">Skip to content</a><header><a class="brand" href="/bloodapi/"><img src="/bloodapi/assets/bloodapi-mark.svg" alt=""> BloodAPI</a><a href="https://github.com/edwinjosechittilappilly/bloodapi">Source on GitHub</a></header><div class="layout"><nav class="desktop-nav" aria-label="Documentation">'
        navigation
        printf '%s\n' '</nav><nav class="mobile-nav" aria-label="Documentation"><details><summary>Guides</summary>'
        navigation
        printf '%s\n' '</details></nav><main id="content">'
        awk -v catalog="$here/catalog.txt" -v source="$source" -v root="$root" -v output="$out" -v fragments="$scratch/fragments" -v scratch="$scratch" -v renderer="$scratch/render" -f "$here/links.awk" "$scratch/fragments/$source.html"
        printf '%s\n' '</main></div><footer>BloodAPI · Apache-2.0 · Independent of the Blood project</footer></body></html>'
    } > "$page/index.html"
done < "$here/catalog.txt"
printf 'Built %s/bloodapi/\n' "$out"
