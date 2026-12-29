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
(cd "$here" && "$blood" --frozen build bloodapi_index.main -o "$scratch/index")
(cd "$here/search-wasm" && "$blood" --frozen build bloodapi_search.main --target wasm32-unknown-unknown --emit cdylib -o "$scratch/search.wasm")
mkdir -p "$scratch/fragments" "$out/bloodapi/assets"
cp -R "$root/docs/assets/." "$out/bloodapi/assets/"
cp "$scratch/search.wasm" "$out/bloodapi/assets/search.wasm"
: > "$out/bloodapi/assets/search.jsonl"

while IFS='|' read -r section title source route || [ -n "$source" ]; do
    mkdir -p "$scratch/fragments/$(dirname "$source")"
    "$scratch/render" "$root/$source" > "$scratch/fragments/$source.html"
    "$scratch/index" "$scratch/fragments/$source.html" "$title" "${route:+$route/}" >> "$out/bloodapi/assets/search.jsonl"
done < "$here/catalog.txt"
if [ "$(wc -c < "$out/bloodapi/assets/search.jsonl")" -gt 4194304 ] || [ "$(wc -l < "$out/bloodapi/assets/search.jsonl")" -gt 4096 ]; then
    echo "Search index exceeds its size limit" >&2
    exit 1
fi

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
        printf '%s\n' '<a class="skip" href="#content">Skip to content</a><header><a class="brand" href="/bloodapi/"><img src="/bloodapi/assets/bloodapi-mark.svg" alt=""> BloodAPI</a><div class="header-links"><a href="/bloodapi/search/">Search</a><a href="https://github.com/edwinjosechittilappilly/bloodapi">Source on GitHub</a></div></header><div class="layout"><nav class="desktop-nav" aria-label="Documentation">'
        navigation
        printf '%s\n' '</nav><nav class="mobile-nav" aria-label="Documentation"><details><summary>Guides</summary>'
        navigation
        printf '%s\n' '</details></nav><main id="content">'
        awk -v catalog="$here/catalog.txt" -v source="$source" -v root="$root" -v output="$out" -v fragments="$scratch/fragments" -v scratch="$scratch" -v renderer="$scratch/render" -f "$here/links.awk" "$scratch/fragments/$source.html"
        printf '%s\n' '</main></div><footer>BloodAPI · Apache-2.0 · Independent of the Blood project</footer></body></html>'
    } > "$page/index.html"
done < "$here/catalog.txt"
mkdir -p "$out/bloodapi/search"
source=''
{
    printf '%s\n' '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Search · BloodAPI</title><link rel="icon" href="/bloodapi/assets/bloodapi-mark.svg"><link rel="stylesheet" href="/bloodapi/assets/native.css"><script src="/bloodapi/assets/search.js" defer></script></head><body>'
    printf '%s\n' '<a class="skip" href="#content">Skip to content</a><header><a class="brand" href="/bloodapi/"><img src="/bloodapi/assets/bloodapi-mark.svg" alt=""> BloodAPI</a><div class="header-links"><a href="/bloodapi/search/" aria-current="page">Search</a><a href="https://github.com/edwinjosechittilappilly/bloodapi">Source on GitHub</a></div></header><div class="layout"><nav class="desktop-nav" aria-label="Documentation">'
    navigation
    printf '%s\n' '</nav><nav class="mobile-nav" aria-label="Documentation"><details><summary>Guides</summary>'
    navigation
    printf '%s\n' '</details></nav><main id="content"><h1>Search the docs</h1><p>Find a guide, heading, or term in the BloodAPI documentation.</p><form id="search-form" role="search"><label for="search-query">Search terms</label><div class="search-controls"><input id="search-query" name="q" type="search" maxlength="128" autocomplete="off"><button type="submit" disabled>Search</button></div></form><p id="search-status" role="status" aria-live="polite">Search requires JavaScript and WebAssembly.</p><ol id="search-results" class="search-results"></ol><noscript><p>Browse the guides using the documentation navigation instead.</p></noscript></main></div><footer>BloodAPI · Apache-2.0 · Independent of the Blood project</footer></body></html>'
} > "$out/bloodapi/search/index.html"
printf 'Built %s/bloodapi/\n' "$out"
