"""Build the typed example in a clean package and check its HTTP contract."""

import http.client
import json
from pathlib import Path
import subprocess
import tempfile

from stream_probe import process
from toolchain import FIXTURE, stage_workspace
from typed_probe import expect_event


def build_example(blood, workspace, example="examples/support-triage/typed-http", entrypoint="support_triage.main"):
    stage_workspace(workspace, example)
    binary = workspace / "triage"
    blood("--frozen", "pkg", "fetch", cwd=workspace)
    blood("--frozen", "build", entrypoint, "-o", binary, cwd=workspace)
    return binary


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-live-core-") as temp:
        workspace = Path(temp)
        binary = build_example(blood, workspace)
        with process([str(binary)], capture_stdout=True) as (_, events):
            document = json.loads(expect_event(events, "OPENAPI ").split(" ", 1)[1])
            port = int(expect_event(events, "PORT ").split()[1])
            routes = document["paths"]["/tickets/{id}"]
            assert set(routes) == {"get", "post"}
            operation = routes["post"]
            assert operation["operationId"] == "create"
            assert {(p["name"], p["in"]) for p in operation["parameters"]} == {
                ("id", "path"), ("priority", "query"), ("X-Tenant", "header"),
            }
            assert "application/problem+json" in operation["responses"]["422"]["content"]
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            try:
                conn.putrequest("GET", "/fixture/forwarding")
                conn.putheader("Forwarded", "for=192.0.2.9;proto=https")
                conn.putheader("X-Forwarded-For", "192.0.2.9")
                conn.putheader("x-forwarded-for", "192.0.2.10")
                conn.putheader("X-Forwarded-Proto", "https")
                conn.putheader("X-Real-IP", "192.0.2.11")
                conn.endheaders()
                reply = conn.getresponse()
                assert reply.status == 200 and reply.read() == b"unset unset"
                for raw, expected in ((b'{"title":"Printer jam"}', 201), (b'{"title":42}', 422)):
                    conn.request("POST", "/tickets/42?priority=2", raw, {
                        "Content-Type": "application/json", "X-Tenant": "demo",
                    })
                    reply = conn.getresponse()
                    body = json.loads(reply.read())
                    assert reply.status == expected, (reply.status, body)
                    if expected == 201:
                        assert body == {"id": 42, "title": "Printer jam", "priority": 2, "tenant": "demo"}
                    else:
                        assert body["errors"] == [{"code": "invalid_type", "pointer": "/title"}]
                for path, tenant_headers, problem in (
                    ("/tickets/invalid?priority=2", [("X-Tenant", "demo")], ("invalid_type", "path", "id")),
                    ("/tickets/42?priority=bad", [("X-Tenant", "demo")], ("invalid_type", "query", "priority")),
                    ("/tickets/42?priority=2&priority=3", [("X-Tenant", "demo")], ("multiple_values", "query", "priority")),
                    ("/tickets/42?priority=2", [], ("required", "header", "X-Tenant")),
                    ("/tickets/42?priority=2", [("X-Tenant", "demo"), ("x-tenant", "other")], ("multiple_values", "header", "X-Tenant")),
                    ("/tickets/42?priority=2", [("x-tEnAnT", "demo")], None),
                    ("/tickets/42?%70riority=2", [("X-Tenant", "demo")], None),
                ):
                    raw = b'{"title":"Printer jam"}'
                    conn.putrequest("POST", path)
                    conn.putheader("Content-Type", "application/json")
                    conn.putheader("Content-Length", str(len(raw)))
                    for name, value in tenant_headers:
                        conn.putheader(name, value)
                    conn.endheaders(raw)
                    reply = conn.getresponse()
                    body = json.loads(reply.read())
                    if problem:
                        code, location, name = problem
                        assert reply.status == 422 and body["errors"] == [
                            {"code": code, "in": location, "name": name},
                        ], (reply.status, body)
                    else:
                        assert reply.status == 201 and body["tenant"] == "demo"
                forged_id = "12345678901234567890123456789012"
                conn.request("POST", "/tickets/42?priority=2", b'{"title":"fixture-invalid-output"}', {
                    "Content-Type": "application/json", "X-Tenant": "demo", "X-Request-Id": forged_id,
                })
                invalid = conn.getresponse()
                payload = invalid.read()
                assert invalid.status == 500 and invalid.getheader("Content-Type") == "application/problem+json"
                request_id = invalid.getheader("X-Request-Id")
                assert len(request_id) == 32 and request_id != forged_id
                assert json.loads(payload) == {
                    "type": "urn:bloodapi:problem:internal-error", "title": "Internal Server Error", "status": 500,
                    "requestId": request_id,
                }
                assert b"fixture-output-canary" not in payload
                assert all("fixture-output-canary" not in value for _, value in invalid.getheaders())
            finally:
                conn.close()
            spec = workspace / "openapi.json"
            spec.write_text(json.dumps(document), encoding="utf-8")
            example = FIXTURE.parent / "typed-http"
            subprocess.run([
                "uv", "run", "--no-project", "--python", "3.12",
                "--with-requirements", example / "requirements.txt", "python",
                example / "client_check.py", spec, str(port),
            ], check=True, timeout=120)
        while not events.empty():
            assert "fixture-output-canary" not in events.get_nowait()
        print("PASS live support-triage OpenAPI metadata, wire responses and output redaction")

    with tempfile.TemporaryDirectory(prefix="bloodapi-hello-core-") as temp:
        workspace = Path(temp)
        binary = build_example(blood, workspace, "examples/hello-ticket", "hello_ticket.main")
        with process([str(binary)], capture_stdout=True) as (_, events):
            port = expect_event(events, "Listening on http://127.0.0.1:").rsplit(":", 1)[1]
            blood("--frozen", "run", "hello_ticket.client.main", "--", port, cwd=workspace, timeout=30)
        print("PASS Hello Ticket server and typed Blood client against current library source")
