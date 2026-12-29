# Native documentation site

The catalog maps repository guides to their published `/bloodapi/` routes. Build from the checkout with Blood v0.0.25:

```sh
cd site/native
blood pkg fetch
BLOOD=blood ./build.sh /tmp/bloodapi-site
blood --frozen run bloodapi_preview.main -- /tmp/bloodapi-site 8000
```

Open <http://127.0.0.1:8000/bloodapi/>. The preview binds only to loopback; supply an available port and an output tree that untrusted users cannot modify while it is being served. The build compiles the locked Markdown renderer once, renders the original guides, copies documentation assets, and rejects missing local targets and fragments. Links to other repository files go to GitHub. The build refuses a non-empty output directory so deleted routes cannot survive. The builder and renderer are for trusted repository guides, not user-submitted Markdown.

`catalog.txt` contains the navigation section, label, repository source and route, separated by `|`. Keep routes stable when updating guides. Search and Pages deployment are not part of this builder.

Run `blood --frozen test -k 'guide Markdown'` here to check the renderer's heading links, tables, code and literal markup.
