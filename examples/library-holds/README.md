# Library Holds

A native Blood-rendered HTML form and typed BloodAPI endpoint share one sample catalogue and listener. Pick a book and pickup branch to receive a sample receipt. **Nothing is reserved, stored, queued, or sent to a library.** There is no account or authentication; do not submit real personal data.

## Run

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Git, curl, and the platform's supported Clang toolchain. From this directory:

```sh
blood pkg fetch
blood --frozen run library_holds.main
```

The manifest pins BloodAPI to Git revision `26b08fdbf10caeefa7397645b268daaa01b28c32`. Open the printed loopback URL. Select **The Night Atlas** and **Riverside Library**, then choose **Request sample hold**. The receipt shows both selections. Use **Make another request** and try **Bookmobile**, which cannot accept holds. The server returns `422` and keeps the selected book so you only have to change the pickup branch.

![Library Holds showing a form for choosing a book and a pickup branch](preview.webp)

In another terminal, replace the port with the printed port:

```sh
base=http://127.0.0.1:53142
curl -i "$base/"
curl -i "$base/holds" -d 'book=atlas&branch=riverside'
curl -i "$base/holds" -d 'book=atlas&branch=bookmobile'
curl -i "$base/api/holds" -H 'Content-Type: application/json' \
  -d '{"book":"garden","branch":"central"}'
curl -i "$base/api/holds" -H 'Content-Type: application/json' \
  -d '{"book":"atlas","branch":"bookmobile"}'
curl -i "$base/openapi.json"
```

The form returns HTML: `200` to load, `201` for the receipt, and `422` when the branch cannot accept holds. The JSON route returns `201` with `{"book":"garden","branch":"central","status":"sample-received"}` or `422 application/problem+json` with `constraint_violation` at `/branch`. `/openapi.json` describes the JSON route and its allowed values.

Both transports validate against the same BloodAPI schema. The URL-encoded form rejects duplicate and extra fields before validation and returns `415` for other media types. The JSON route also rejects missing and wrongly typed fields. Stop the server with Ctrl+C.
