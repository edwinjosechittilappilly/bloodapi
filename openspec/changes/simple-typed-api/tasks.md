# Tasks

## 1. Public typed HTTP startup

- [x] 1.1 Implement named typed operation registration and checked serving over the native app, without consumer-written Exchange or lane setup. Validate method and registered route identity, duplicate or absent operations, and compiled router coverage before bind.
- [x] 1.2 Serve the one generated OpenAPI document at `/openapi.json`; reject application overlap before startup and prevent unchecked routes. Prove actual 200 and 201, 422 before handler, wrong-method and missing-route problems, checked output and OpenAPI schema with focused native tests.

## 2. Independent package and example

- [x] 2.1 Build a compact external example against the exact fetchable Git revision using its frozen package lock. Validate real loopback GET, POST, invalid input and OpenAPI from the printed listener address; record the compiler and dependency pins.
- [x] 2.2 Put the short runnable example in the README and fast-start tutorial. Preserve Hello Ticket's advanced walkthrough and qualify the exact README snippet, docs and final branch before merge.
