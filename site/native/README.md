# Native documentation site

The catalog maps repository guides to their published `/bloodapi/` routes. Build from the checkout with the [pinned Blood compiler](../../docs/releases/preview.md#inspect-a-candidate-without-changing-it):

```sh
cd site/native
blood pkg fetch
BLOOD=blood ./build.sh /tmp/bloodapi-site
blood --frozen run bloodapi_preview.main -- /tmp/bloodapi-site 8000
```

Open <http://127.0.0.1:8000/bloodapi/>. The preview binds only to loopback; supply an available port and an output tree that untrusted users cannot modify while it is being served. The build compiles the locked Markdown renderer once, renders the original guides, copies documentation assets, and rejects missing local targets and fragments. Links to other repository files go to GitHub. The build refuses a non-empty output directory so deleted routes cannot survive. The builder and renderer are for trusted repository guides, not user-submitted Markdown.

`catalog.txt` contains the navigation section, label, repository source and route, separated by `|`. Keep routes stable when updating guides. The builder creates a local search index from rendered guide sections and compiles the Blood matcher to WebAssembly. Building search requires a Clang with the WebAssembly target and `wasm-ld`; on macOS with Homebrew LLVM and LLD, set `BLOOD_CC=/opt/homebrew/opt/llvm/bin/clang` and `BLOOD_WASM_LD=/opt/homebrew/opt/lld/bin/wasm-ld`. Search runs locally; JavaScript and WebAssembly are required, but guide navigation works without them.

Run `blood --frozen test -k 'guide Markdown' -k 'search text'` here to check heading links, tables, code, literal markup, and search text.

Pull requests build and validate the site. Only a push to `trunk` can publish it, and Pages receives that workflow run's validated artifact. The deployed site does not run the preview server.
