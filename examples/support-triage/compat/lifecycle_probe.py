"""Exercise startup, readiness, late admission, and transport drain on real sockets."""

import argparse
from collections import Counter
from contextlib import ExitStack
import http.client
import json
import os
from pathlib import Path
import select
import socket
import subprocess
import tempfile
import time

from core_probe import build_example
from stream_probe import process
from toolchain import candidate
from typed_probe import wait_for_accept


def request(port, method, path, body=None, headers=None, expect_headers=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=4)
    try:
        conn.request(method, path, body, headers or {"Content-Type": "application/json"})
        response = conn.getresponse()
        for name, value in (expect_headers or {}).items():
            assert response.getheader(name) == value, (name, response.getheaders())
        return response.status, response.read()
    finally:
        conn.close()


def receive(sock):
    with http.client.HTTPResponse(sock) as response:
        response.begin()
        return response.status, response.read()


def receive_timeout(sock):
    try:
        status, _ = receive(sock)
    except (http.client.RemoteDisconnected, ConnectionResetError):
        # The native receive budget can close the wire without a response.
        return
    assert status == 408, status


def probe_receive_bounds(port):
    with socket.create_connection(("127.0.0.1", port), timeout=4) as sock:
        sock.sendall(b"GET /health/live HTTP/1.1\r\nHost: localhost\r\nX-Large: " + b"x" * 1100 + b"\r\n\r\n")
        assert receive(sock)[0] == 431
    def status(wire):
        with socket.create_connection(("127.0.0.1", port), timeout=4) as sock:
            sock.sendall(wire)
            return receive(sock)[0]

    prefix = b"GET /health/live HTTP/1.1\r\nHost: localhost\r\n"
    padding = prefix + b"X-Padding: "
    assert status(padding + b"x" * (1024 - len(padding) - 4) + b"\r\n\r\n") == 200
    assert status(prefix + b"X-Extra: 1\r\n" * 15 + b"\r\n") == 200
    assert status(prefix + b"X-Extra: 1\r\n" * 16 + b"\r\n") == 431
    assert request(port, "POST", "/support/exports", b" " * 256)[0] == 422
    assert request(port, "POST", "/support/exports", b"x" * 257)[0] == 413
    with socket.create_connection(("127.0.0.1", port), timeout=4) as sock:
        sock.sendall(b"POST /support/exports HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\n\r\n101\r\n" + b"x" * 257 + b"\r\n0\r\n\r\n")
        assert receive(sock)[0] == 413
    chunked = b"POST /support/exports HTTP/1.1\r\nHost: localhost\r\nTransfer-Encoding: chunked\r\n\r\n"
    chunks = (b"1;fixture=" + b"x" * 64 + b"\r\n \r\n") * 6
    tail = b"1;fixture=" + b"x" * 18 + b"\r\n \r\n0\r\n\r\n"
    assert len(chunks + tail) == 512
    # Keep the decoded payload, request and accepted chunk extension shape identical.
    assert status(chunked + chunks + tail) == 422
    assert status(chunked + chunks + tail.replace(b"fixture=", b"fixture=x", 1)) == 413
    for wire in (
        b"GET /health/live HTTP/1.1\r\nHost: localhost\r\n",
        b"POST /support/exports HTTP/1.1\r\nHost: localhost\r\nContent-Length: 20\r\n\r\n{",
    ):
        with socket.create_connection(("127.0.0.1", port), timeout=3) as sock:
            sock.sendall(wire)
            receive_timeout(sock)
    with socket.create_connection(("127.0.0.1", port), timeout=3) as sock:
        sock.sendall(b"GET /health/live HTTP/1.1\r\nHost: localhost\r\nX-Drip: ")
        started = time.monotonic()
        sent = 0
        while not select.select([sock], [], [], 0.1)[0]:
            assert time.monotonic() - started < 2.5, "read progress extended the total budget"
            try:
                sock.sendall(b"x")
            except (BrokenPipeError, ConnectionResetError):
                break
            sent += 1
        elapsed = time.monotonic() - started
        assert sent >= 9 and 1.2 <= elapsed < 2.5, (sent, elapsed)
        receive_timeout(sock)


def probe_stale_dependency(binary):
    env = os.environ | {"BLOODAPI_FIXTURE_FAST_EXPIRY": "1"}
    with process([str(binary)], capture_stdout=True, env=env) as (child, events):
        ready_event = events.get(timeout=4)
        assert ready_event.startswith("PORT "), ready_event
        port = int(ready_event.split()[1])
        assert request(port, "GET", "/health/ready") == (200, b"ready")
        deadline = time.monotonic() + 3
        while request(port, "GET", "/health/ready") == (200, b"ready"):
            assert time.monotonic() < deadline, "dependency report did not expire"
            time.sleep(0.025)
        assert request(port, "GET", "/health/ready") == (503, b"not ready")
        assert request(port, "GET", "/health/live") == (200, b"live")
        assert request(port, "POST", "/support/exports", '{"queue":"billing"}')[0] == 503
        assert request(port, "POST", "/fixture/dependency/up")[0] == 200
        assert request(port, "GET", "/health/ready") == (200, b"ready")
        assert request(port, "POST", "/fixture/drain")[0] == 200
        assert child.wait(timeout=4) == 0
    assert "EXPORT_ENTER" not in list(events.queue)


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-life-") as temp:
        binary = build_example(blood, Path(temp), "lifecycle", "support_lifecycle.main")
        failed_startup = subprocess.run(
            [str(binary)], env=os.environ | {"BLOODAPI_FIXTURE_DUPLICATE_EXPORT": "1"},
            capture_output=True, timeout=4, check=False,
        )
        assert failed_startup.returncode != 0
        assert b"RouteConflict" in failed_startup.stderr and b"PORT " not in failed_startup.stderr, (
            failed_startup.stderr
        )
        seen = Counter()
        with process([str(binary)], capture_stdout=True) as (child, events):
            def next_event():
                line = events.get(timeout=4)
                seen[line] += 1
                return line

            def wait_for_event(prefix):
                while True:
                    line = next_event()
                    if line.startswith(prefix):
                        return line

            port = int(wait_for_event("PORT ").split()[1])
            probe_receive_bounds(port)
            assert request(port, "GET", "/health/live") == (200, b"live")
            assert request(port, "GET", "/health/ready") == (200, b"ready")
            preflight = {
                "Origin": "https://console.example",
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": "content-type",
            }
            assert request(port, "OPTIONS", "/support/exports", headers=preflight, expect_headers={
                "Access-Control-Allow-Origin": "https://console.example",
                "Access-Control-Allow-Methods": "POST",
                "Access-Control-Allow-Headers": "Content-Type",
                "Vary": "Origin, Access-Control-Request-Method, Access-Control-Request-Headers",
            }) == (204, b"")
            assert request(port, "OPTIONS", "/support/exports", headers={
                **preflight, "Origin": "https://other.example"
            })[0] == 403
            assert request(port, "POST", "/fixture/dependency/down")[0] == 200
            assert request(port, "GET", "/health/ready")[0] == 503
            assert request(port, "OPTIONS", "/support/exports", headers=preflight)[0] == 503
            assert request(port, "POST", "/support/exports", '{"queue":"billing"}')[0] == 503
            assert request(port, "POST", "/fixture/dependency/up")[0] == 200
            assert request(port, "POST", "/exports", '{"queue":"billing"}')[0] == 404
            status, body = request(port, "POST", "/support/exports", '{"queue":"billing"}', headers={
                "Content-Type": "application/json",
                "Origin": "https://console.example",
            }, expect_headers={"Access-Control-Allow-Origin": "https://console.example", "Vary": "Origin"})
            assert status == 200 and json.loads(body) == {"queue": "billing", "exported": True}
            wait_for_event("EXPORT_ENTER")
            assert request(port, "GET", "/exports/worker") == (200, b"worker export completed")
            assert request(port, "POST", "/exports/worker/slow") == (
                504, b"worker export exceeded its execution budget"
            )
            wait_for_event("WORKER_ENTER")
            wait_for_event("WORKER_CLEANUP")
            assert request(port, "GET", "/exports/worker") == (200, b"worker export completed")

            with ExitStack() as stack:
                sockets = [stack.enter_context(socket.create_connection(("127.0.0.1", port), timeout=4)) for _ in range(4)]
                for sock in sockets:
                    wait_for_accept(child.pid, port, sock.getsockname()[1])
                live, ready, idle, partial = sockets
                partial.sendall(b"POST /support/exports HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: 19\r\nExpect: 100-continue\r\n\r\n{")
                assert b"100 Continue" in partial.recv(1024)
                worker = stack.enter_context(socket.create_connection(("127.0.0.1", port), timeout=4))
                worker.sendall(b"POST /exports/worker/drain HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
                wait_for_event("WORKER_ENTER")
                assert request(port, "POST", "/fixture/drain")[0] == 200
                assert receive(worker) == (503, b"worker export canceled during drain")
                pending = {"WORKER_CLEANUP", "DRAIN"}
                while pending:
                    pending.discard(next_event())
                live.sendall(b"GET /health/live HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
                ready.sendall(b"GET /health/ready HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
                idle.sendall(b"POST /support/exports HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: 2\r\n\r\n{}")
                partial.sendall(b'"queue":"billing"}')
                assert receive(live) == (200, b"live")
                assert receive(ready) == (503, b"not ready")
                for sock in (idle, partial):
                    status, body = receive(sock)
                    assert status == 503 and json.loads(body)["type"] == "urn:bloodapi:problem:service-unavailable"
            assert child.wait(timeout=4) == 0
        while not events.empty():
            seen[events.get_nowait()] += 1
        assert seen["EXPORT_ENTER"] == 1, seen
        assert seen["WORKER_ENTER"] == seen["WORKER_CLEANUP"] == 2, seen
        probe_stale_dependency(binary)
    print("PASS receive limits, readiness recovery, cooperative worker timeout and drain, late-head and incomplete-body refusal")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)
