# Catalog Browser

A standalone Blood app with a sample support catalog. The **Billing** and **Technical** links navigate between native HTML pages; **View Billing JSON** and **View Technical JSON** open the corresponding typed representations. Listings are illustrative, not real support articles. No JavaScript, user data, application cache, or cache middleware is involved.

## Run

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Git, curl, and a supported Clang (16+ on Linux x86-64, upstream 18+ on AArch64, or Apple Clang 17+ on macOS arm64). From this directory:

```sh
blood pkg fetch
blood --frozen run catalog_browser.main
```

The pinned Git dependency and lockfile allow this directory to run independently of the checkout. Open the printed loopback URL and select **Billing** or **Technical**. Stop with Ctrl+C.

![Catalog Browser showing the sample Billing listings and a link to their JSON representation](preview.webp)

## Observe HTTP revalidation

In another terminal, replace the port with the one printed by the server. Use GET to compare the bodies and HEAD to check the validator without downloading the catalog:

```sh
base=http://127.0.0.1:53142
curl -sS -D headers -o billing.json "$base/api/billing"
cat headers billing.json
etag=$(awk 'tolower($1)=="etag:" {sub(/\r$/, "", $2); print $2}' headers)
curl -sS -D - -o /dev/null -w '%{http_code} %{size_download}\n' \
  -H "If-None-Match: $etag" "$base/api/billing"
curl -sS -D - -o technical.json -w '%{http_code} %{size_download}\n' \
  -H "If-None-Match: $etag" "$base/api/technical"
curl -sS -D - -o /dev/null -w '%{http_code} %{size_download}\n' \
  -H "If-None-Match: $etag" -H 'If-None-Match: invalid' "$base/api/billing"
curl -sS -I -H "If-None-Match: $etag" "$base/api/billing"
```

Billing returns `200` JSON with `ETag: "catalog-json-v1-billing"` and `Cache-Control: public, max-age=0, must-revalidate`. A matching GET returns `304 0`, retaining both headers and no body. Sending the Billing tag to Technical returns `200` with a nonempty JSON body and `ETag: "catalog-json-v1-technical"`. A matching first field followed by a malformed second field returns `200`; the entire condition must be valid. A matching HEAD also returns `304` with no body. The HTML pages themselves are not conditional responses.

The native route handler uses BloodAPI's `checked_conditional_reply` for its typed JSON operations. It validates the JSON response and applies the conditional response policy, including repeated `If-None-Match` fields; `bloodapi.serve` is not used because it expects all registered routes to be checked JSON, whereas this app also serves HTML. Both views use the same in-memory sample records. The strong ETags are explicit representation identities, not hashes: update the JSON version in both identities whenever the serialized data, schema, or content coding changes. There is no persistence or mechanism that automatically detects changes. Cache-Control expresses HTTP reuse policy; it does not configure an application cache.
