# Ticket lifecycle

A local helpdesk integration records a printer incident, filters the open queue, replaces the ticket after investigation, marks it resolved, and removes it. This is a deliberately small, **single-ticket, in-memory** demonstration: ID 1 is the only slot, a second create returns 409, and a restart loses the data. It has no authentication, tenant isolation, persistence, concurrency guarantee, or production deployment profile. Do not use it for real customer tickets.

## Run independently

Install [Blood 0.0.30](https://github.com/anomalyco/blood/releases/tag/v0.0.30), Clang 16 or newer on Linux x86-64, upstream Clang 18 or newer on AArch64, or Apple Clang 17 or newer on macOS arm64, plus Git, curl, jq and Perl with its standard `IO::Socket::INET` module. The manifest and lock pin BloodAPI and its Blood dependencies; no checkout-relative sources or credentials are needed. Network access is needed for the initial package fetch.

```sh
cd examples/ticket-lifecycle
blood pkg fetch
./replay.sh
```

You can instead copy this directory to a clean location and run the same commands there. The replay starts the server on an ephemeral loopback port, checks the requests and errors below, then stops it. For manual requests start `blood --frozen run ticket_lifecycle.main`, read the printed `PORT`, and set `base=http://127.0.0.1:PORT` in another terminal.

## Example requests and output

```sh
curl -sS "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":"Printer jam","status":"open"}'
# 201: {"id":1,"title":"Printer jam","status":"open"}
curl -sS "$base/tickets?status=open"
# 200: {"tickets":[{"id":1,"title":"Printer jam","status":"open"}]}
curl -sS "$base/tickets/1"
# 200: {"id":1,"title":"Printer jam","status":"open"}
curl -sS -X PUT "$base/tickets/1" -H 'Content-Type: application/json' \
  -d '{"title":"Printer offline","status":"pending"}'
# 200: {"id":1,"title":"Printer offline","status":"pending"}
curl -sS -X PATCH "$base/tickets/1" -H 'Content-Type: application/json' \
  -d '{"status":"resolved"}'
# 200: {"id":1,"title":"Printer offline","status":"resolved"}
curl -I "$base/tickets?status=resolved"
# 200, Content-Type and Content-Length match GET; no response body
curl -I "$base/tickets"
# 400, same as GET without the required status filter; no response body
curl -I "$base/tickets/1"
# 200, Content-Type and Content-Length match GET; no response body
curl -i -X OPTIONS "$base/tickets"
# 200, Allow: GET, POST, HEAD, OPTIONS; body: OK
curl -i -X PUT "$base/tickets"
# 405, Allow: GET, HEAD, POST, OPTIONS
curl -sS -X DELETE "$base/tickets/1"
# 200: {"id":1,"deleted":true}
```

The list filter is required and matches status exactly; an unmatched filter returns an empty list. PUT requires both fields; PATCH changes only the required `status` field and preserves the title. A malformed JSON body returns 400. An invalid typed field returns 422 Problem Details; for example `POST /tickets` with `{"title":42,"status":"open"}` contains `{"code":"invalid_type","pointer":"/title"}` in its `errors` array and does not create a ticket. Missing ticket, occupied slot, and missing list filter return 404, 409, and 400 respectively. The replay also checks rejected PUT/PATCH leave the stored ticket unchanged.

## What is provided by which layer

- Blood's upstream `@derive(http.Api)` registers the methods and binds path, query, and body. GET list is dispatched directly to upstream HTTP: the current BloodAPI schema validator does not support arrays, so the `tickets` array is **not** a BloodAPI-validated output. Missing-filter 400 is upstream HTTP behavior.
- GET detail, POST, PUT, PATCH and DELETE go through BloodAPI typed dispatch for request/output validation. This example calls `bloodapi.validate` on those operations and uses the upstream server bind because the router also contains the upstream-only list route; it does not claim BloodAPI's full router-registration check for this mixed app.
- HEAD uses Blood's upstream GET fallback on both the collection and detail routes. It executes the matched upstream handler, without BloodAPI typed dispatch, and suppresses the body while preserving the representation's Content-Type and Content-Length. The same existence guard applies to detail; unfiltered collection HEAD returns the upstream 400. OPTIONS is a separately registered upstream route for the collection, not a BloodAPI typed operation; it advertises the collection methods and appears in the router's 405 Allow header. OPTIONS on the detail route returns 405.
- BloodAPI currently accepts declared success statuses from 200 through 299 except 204 and 205. DELETE therefore returns an honestly typed **200 JSON receipt**, not a claimed typed 204. The example's 404 and 409 guards are upstream text responses, not BloodAPI Problem Details. The guard's separate existence check is not an atomic concurrency boundary.

The replay verifies this particular pinned package over loopback, including each method and failure paths. Its raw HTTP checks compare GET and HEAD status, Content-Type, and Content-Length and verify that HEAD sends no body. This is not independent client, security, load, or release qualification. For a real helpdesk use a durable store and enforce identity, tenant boundaries, atomic writes, and an independently reviewed contract.
