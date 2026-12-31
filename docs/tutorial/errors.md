# Errors

With the [Hello Ticket server](first-steps.md#run-the-example) running, send a number where the title must be a string:

```sh
base=http://127.0.0.1:53142 # replace with the printed URL
curl -i "$base/tickets" -H 'Content-Type: application/json' \
  -d '{"title":42}'
```

The status is `422 Unprocessable Content` and the content type is `application/problem+json`. The `errors` array includes:

```json
{"code":"invalid_type","pointer":"/title"}
```

The pointer identifies the invalid JSON field. A request ID in the problem matches the response's `X-Request-Id`; its value changes per request. See [Problem Details](../core/problem-details.md) for correlation, transport boundaries, and other error cases.

Next: [Testing and OpenAPI](testing-openapi.md).
