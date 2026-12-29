# Blood guide renderer

Render a Markdown guide from this repository with Blood v0.0.25:

```sh
cd site/native
blood --frozen pkg fetch
blood --frozen run bloodapi_docs.main -- ../../docs/core/lifecycle.md
```

The command prints an HTML fragment with the `application-lifecycle` heading ID. It expects exactly one readable UTF-8 Markdown file. An invalid invocation exits `2`; a read or write failure exits `1`.

Use this tool on repository guides only. It escapes raw HTML and filters link schemes using Blood's pinned [Markdown renderer](https://github.com/anomalyco/blood/blob/v0.0.25/pkg/md/md.blood). It is not a sanitizer for Markdown uploaded or submitted to an application. The site builder owns page wrappers, link rewriting and validation.

Run `blood --frozen test -k 'guide Markdown'` from this directory to check heading links, tables, code and literal markup.
