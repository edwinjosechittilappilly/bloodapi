"""Measure correlated nginx-local refusals with a real Blood upstream."""

import argparse
import http.client
import json
from pathlib import Path
import socket
import subprocess
import tempfile
import time

from problem_nginx import PROBLEMS, configure
from stream_probe import nginx, process
from toolchain import candidate
from typed_probe import expect_event, request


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
    with tempfile.TemporaryDirectory(prefix="bloodapi-problems-") as temp:
        directory = Path(temp)
        binary = directory / "upstream"
        blood("--frozen", "build", "triage_contract.main", "-o", binary)
        version = subprocess.run(["nginx", "-v"], capture_output=True, text=True, check=True)
        print(version.stderr.strip(), flush=True)
        with process([str(binary)], capture_stdout=True) as (_, events):
            upstream = int(expect_event(events, "PORT ").split()[1])
            with nginx(directory, upstream, configure=configure) as port:
                status, payload = request(port, '{"title":"baseline"}')
                assert status == 201 and json.loads(payload)["calls"] == 1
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
                assert status == 201 and json.loads(payload)["calls"] == 2
            for name in ("access.log", "error.log"):
                assert "fixture-ingress-canary" not in (directory / name).read_text(), name
        while not events.empty():
            assert "fixture-ingress-canary" not in events.get_nowait()
        if failures:
            raise ExceptionGroup("Ingress status cases not qualified", failures)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)
