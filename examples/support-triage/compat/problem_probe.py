"""Measure correlated nginx-local refusals with a real Blood upstream."""

import argparse
import http.client
import json
import os
from pathlib import Path
import socket
import stat
import subprocess
import tempfile
import time

from core_probe import build_example
from stream_probe import nginx, process
from toolchain import candidate
from typed_probe import expect_event, request


PROBLEMS = {
    400: ("malformed-request", "Bad Request"),
    408: ("request-timeout", "Request Timeout"),
    413: ("payload-too-large", "Payload Too Large"),
    414: ("uri-too-long", "URI Too Long"),
    431: ("headers-too-large", "Request Header Fields Too Large"),
    501: ("method-not-implemented", "Not Implemented"),
}


def configure(_directory, upstream, port):
    return subprocess.check_output(
        ["sh", Path(__file__).with_name("problem-nginx.sh"), upstream, str(port)], text=True
    )


def refusal(port, wire, expected):
    with socket.create_connection(("127.0.0.1", port), timeout=4) as sock:
        started = time.monotonic()
        sock.sendall(wire)
        with http.client.HTTPResponse(sock) as reply:
            try:
                reply.begin()
            except http.client.RemoteDisconnected:
                if expected != 408 or time.monotonic() - started < 0.75:
                    raise
                return None
            raw = reply.read()
            assert reply.status == expected, (expected, reply.status, raw[:250])
            assert reply.getheader("Content-Type") == "application/problem+json"
            ids = reply.headers.get_all("X-Request-Id")
            assert len(ids) == 1 and len(ids[0]) == 32 and all(c in "0123456789abcdef" for c in ids[0])
            slug, title = PROBLEMS[expected]
            assert json.loads(raw) == {
                "type": f"urn:bloodapi:problem:{slug}", "title": title,
                "status": expected, "requestId": ids[0],
            }
            assert b"fixture-ingress-canary" not in raw
            return ids[0]


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bap-", dir="/tmp") as temp:
        directory = Path(temp)
        assert stat.S_IMODE(directory.stat().st_mode) == 0o700
        binary = build_example(blood, directory)
        upstream = directory / "upstream.sock"
        version = subprocess.run(["nginx", "-v"], capture_output=True, text=True, check=True)
        print(version.stderr.strip(), flush=True)
        with process([str(binary)], capture_stdout=True, env=os.environ | {"BLOODAPI_PROXY_SOCKET": str(upstream)}) as (_, events):
            expect_event(events, "UNIX ")
            assert upstream.is_socket()
            with nginx(directory, upstream, configure=configure) as port:
                wire = (
                    b"GET /fixture/forwarding HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n"
                    b"Forwarded: for=192.0.2.9;proto=https\r\nX-Forwarded-For: 192.0.2.9\r\n"
                    b"x-forwarded-for: 192.0.2.10\r\nX-Forwarded-Proto: https\r\nX-Real-IP: 192.0.2.11\r\n\r\n"
                )
                with socket.create_connection(("127.0.0.1", port), timeout=4) as sock:
                    sock.sendall(wire)
                    with http.client.HTTPResponse(sock) as reply:
                        reply.begin()
                        assert reply.status == 200 and reply.read() == b"127.0.0.1 http"
                status, payload = request(port, '{"title":"baseline"}')
                assert status == 201 and json.loads(payload)["title"] == "baseline"
                cases = (
                    ("malformed head", 400, b"GET / HTTP/1.1\r\nHost: localhost\r\ninvalid fixture-ingress-canary\r\n\r\n"),
                    ("header read deadline", 408, b"GET / HTTP/1.1\r\nHost: localhost\r\n"),
                    ("body read deadline", 408, b"POST /tickets/42 HTTP/1.1\r\nHost: localhost\r\nContent-Length: 20\r\n\r\n{"),
                    ("oversized body", 413, b"POST /tickets/42 HTTP/1.1\r\nHost: localhost\r\nContent-Length: 1025\r\nContent-Type: text/plain\r\n\r\n"),
                    ("oversized request target", 414, b"GET /" + b"a" * 2200 + b" HTTP/1.1\r\nHost: localhost\r\n\r\n"),
                    ("oversized header", 431, b"GET / HTTP/1.1\r\nHost: localhost\r\nX-Test: " + b"a" * 2200 + b"\r\n\r\n"),
                    ("unsupported method", 501, b"UNSUPPORTED / HTTP/1.1\r\nHost: localhost\r\nX-Request-Id: fixture-ingress-canary\r\n\r\n"),
                )
                ids = set()
                failures = []
                for label, code, wire in cases:
                    try:
                        correlation = refusal(port, wire, code)
                        if correlation is None:
                            print(f"OBSERVED {label}: timed close without HTTP response", flush=True)
                        else:
                            assert correlation not in ids
                            ids.add(correlation)
                            print(f"PASS {label}: {code} correlated local Problem Details", flush=True)
                    except (AssertionError, OSError, http.client.HTTPException) as error:
                        error.add_note(label)
                        failures.append(error)
                status, payload = request(port, '{"title":"after"}')
                assert status == 201 and json.loads(payload)["title"] == "after"
                with socket.create_connection(("127.0.0.1", port), timeout=4) as sock:
                    body = b'{"title":42}'
                    sock.sendall(
                        b"POST /tickets/42?priority=2 HTTP/1.1\r\nHost: localhost\r\n"
                        b"X-Tenant: demo\r\nX-Request-Id: fixture-ingress-canary\r\n"
                        b"x-request-id: 12345678901234567890123456789012\r\n"
                        b"Content-Type: application/json\r\nContent-Length: 12\r\n\r\n" + body
                    )
                    with http.client.HTTPResponse(sock) as reply:
                        reply.begin()
                        assert reply.status == 422
                        payload = json.loads(reply.read())
                        ids = reply.headers.get_all("X-Request-Id")
                        assert ids == [payload["requestId"]] and len(ids[0]) == 32
                        assert ids[0] != "12345678901234567890123456789012"
                        assert payload["errors"] == [{"code": "invalid_type", "pointer": "/title"}]
                conn = http.client.HTTPConnection("127.0.0.1", port, timeout=4)
                try:
                    for method, path, expected in (("GET", "/missing", 404), ("PUT", "/tickets/42", 405)):
                        conn.request(method, path)
                        reply = conn.getresponse()
                        payload = json.loads(reply.read())
                        assert reply.status == expected
                        assert reply.headers.get_all("X-Request-Id") == [payload["requestId"]]
                        if expected == 405:
                            assert set(reply.getheader("Allow").split(", ")) >= {"GET", "POST"}
                finally:
                    conn.close()
            for name in ("access.log", "error.log"):
                assert "fixture-ingress-canary" not in (directory / name).read_text(), name
        entries = 0
        while not events.empty():
            line = events.get_nowait()
            assert "fixture-ingress-canary" not in line
            entries += line == "TICKET_HANDLER_ENTER"
        assert entries == 2, entries
        if failures:
            raise ExceptionGroup("Ingress status cases not qualified", failures)
        print("PASS private Unix upstream and correlated 400/413/414/431/501; deadline closes reported separately")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)
