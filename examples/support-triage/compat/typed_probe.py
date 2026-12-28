"""Observe Blood's generated ticket operation on a real loopback listener."""

import argparse
from contextlib import nullcontext
import http.client
import json
import queue
import socket
import subprocess
import tempfile
import threading
import time
from pathlib import Path

from toolchain import candidate

PATH = "/tickets/42?priority=2"


def request(port, body, tenant="allowed"):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        conn.request("POST", PATH, body=body, headers={"Content-Type": "application/json", "X-Tenant": tenant})
        response = conn.getresponse()
        return response.status, response.read().decode("utf-8")
    finally:
        conn.close()


def emit(name, result):
    print(f"{name}: status={result[0]} body={result[1]}", flush=True)


def expect_event(events, prefix, timeout=4):
    deadline = time.monotonic() + timeout
    while True:
        try:
            line = events.get(timeout=max(0, deadline - time.monotonic()))
        except queue.Empty:
            raise RuntimeError(f"missing listener event {prefix!r}") from None
        print("listener:", line, flush=True)
        if line.startswith(prefix):
            return line


def partial(port, tenant):
    sock = socket.create_connection(("127.0.0.1", port), timeout=3)
    sock.sendall((f"POST {PATH} HTTP/1.1\r\nHost: localhost\r\nX-Tenant: {tenant}\r\n"
                  "Content-Type: application/json\r\nContent-Length: 100\r\nExpect: 100-continue\r\n\r\n{").encode())
    reply = sock.recv(4096)
    if b"100 Continue" not in reply:
        sock.close()
        raise RuntimeError(f"partial request was not admitted: {reply!r}")
    return sock


def wait_for_close(pid, port, peer):
    address = f"n127.0.0.1:{port}->127.0.0.1:{peer}"
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        sockets = subprocess.run(
            ["lsof", "-nP", "-a", "-p", str(pid), "-iTCP", "-Fn"],
            capture_output=True, text=True, timeout=2,
        )
        if sockets.returncode not in (0, 1):
            raise RuntimeError(f"lsof failed: {sockets.stderr}")
        if address not in sockets.stdout.splitlines():
            print(f"server closed partial-body socket with client port {peer}", flush=True)
            return
        time.sleep(0.02)
    raise RuntimeError("server retained partial-body socket after disconnect")


def wait_for_accept(pid, port, peer):
    address = f"n127.0.0.1:{port}->127.0.0.1:{peer}"
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        sockets = subprocess.run(
            ["lsof", "-nP", "-a", "-p", str(pid), "-iTCP", "-sTCP:ESTABLISHED", "-Fn"],
            capture_output=True, text=True, timeout=2,
        )
        if address in sockets.stdout.splitlines():
            print(f"reactor accepted idle socket with client port {peer}", flush=True)
            return
        time.sleep(0.02)
    raise RuntimeError("listener did not expose an accepted idle socket before drain")


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-typed-") as temp:
        executable = Path(temp) / "ticket"
        with nullcontext(blood) as blood:
            blood("--frozen", "build", "triage_typed.main", "-o", str(executable))
            with subprocess.Popen([executable], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True) as child:
                events = queue.Queue()
                def read_events():
                    for line in child.stderr:
                        events.put(line.rstrip("\n"))
                threading.Thread(target=read_events, daemon=True).start()
                try:
                    schema = json.loads(expect_event(events, "{"))
                    result_schema = json.loads(expect_event(events, "RESULT_SCHEMA ").split(" ", 1)[1])
                    title_minimum = result_schema["properties"]["title"]["minLength"]
                    assert title_minimum == 1
                    metadata = expect_event(events, "META ").split()
                    params = {}
                    for _ in range(4):
                        _, name, wire_name, type_name, required = expect_event(events, "PARAM ").split()
                        params[name] = (wire_name, type_name, required)
                    port = int(expect_event(events, "PORT ").split()[1])
                    print("generated schema:", json.dumps(schema, sort_keys=True), flush=True)
                    operation = schema.get("paths", {}).get("/tickets/{id}", {}).get("post", {})
                    dimensions = {
                        "parameters": bool(operation.get("parameters")),
                        "request body schema": bool(operation.get("requestBody")),
                        "201 response schema": bool(operation.get("responses", {}).get("201", {}).get("content")),
                        "error responses": all(str(code) in operation.get("responses", {}) for code in (400, 403, 422, 429)),
                    }
                    print("generated schema coverage:", dimensions, flush=True)
                    print("declared result schema fragment:", json.dumps(result_schema, sort_keys=True), flush=True)
                    valid = request(port, '{"title":"help"}')
                    emit("valid", valid)
                    if metadata[1:] != ["create", "/tickets/{id}", "201", "TicketResult"]:
                        raise RuntimeError(f"unexpected endpoint descriptor: {metadata}")
                    if params != {
                        "id": ("id", "u64", "true"),
                        "priority": ("priority", "u64", "true"),
                        "tenant": ("X-Tenant", "str", "true"),
                        "input": ("input", "TicketInput", "true"),
                    }:
                        raise RuntimeError(f"unexpected parameter descriptors: {params}")
                    expected = {"id": 42, "title": "help", "tenant": "allowed", "priority": 2, "calls": 1}
                    if valid[0] != int(metadata[3]) or json.loads(valid[1]) != expected:
                        raise RuntimeError(f"valid control failed descriptor/binding comparison: {valid!r}")
                    print("wire status and bound values match endpoint descriptor: yes", flush=True)
                    calls = 1
                    permitted = request(port, '{"title":"help"}', "quota")
                    emit("quota first request", permitted)
                    if permitted[0] != int(metadata[3]) or json.loads(permitted[1]).get("calls") != calls + 1:
                        raise RuntimeError(f"quota fixture did not admit its first request: {permitted!r}")
                    calls += 1
                    for label, body, tenant, target in [
                        ("malformed JSON", "{bad", "allowed", 400),
                        ("invalid input (number for title)", '{"title":7}', "allowed", 422),
                        ("denial", '{"title":"help"}', "denied", 403),
                        ("quota exhausted", '{"title":"help"}', "quota", 429),
                    ]:
                        result = request(port, body, tenant)
                        emit(label, result)
                        print(f"{label} target={target}: {'match' if result[0] == target else 'UNQUALIFIED mismatch'}", flush=True)
                        after = request(port, '{"title":"after"}')
                        emit(f"valid after {label}", after)
                        if after[0] == 201:
                            observed = json.loads(after[1])["calls"]
                            print(f"{label} service entries: {observed - calls - 1}", flush=True)
                            calls = observed
                        else:
                            print(f"UNQUALIFIED: listener failed after {label}", flush=True)
                    invalid_output = request(port, '{"title":""}')
                    emit("empty-title output", invalid_output)
                    if invalid_output[0] == 201:
                        title = json.loads(invalid_output[1])["title"]
                        print("declared minLength response comparison:", "match" if len(title) >= title_minimum else "UNQUALIFIED mismatch", flush=True)
                    with socket.create_connection(("127.0.0.1", port), timeout=3) as sock:
                        sock.sendall(b"POST /tickets/42 HTTP/1.1\r\nBad Header: x\r\n\r\n")
                        try:
                            wire = sock.recv(4096)
                        except ConnectionResetError:
                            wire = b"<connection reset>"
                    print("parser refusal:", repr(wire), flush=True)
                    # Prove the reservation fixture releases on a normally completed request.
                    for label in ("normal reservation", "normal reservation reacquired"):
                        emit(label, request(port, '{"title":"normal"}', "reserve"))
                        head = expect_event(events, "HEAD ")
                        while not head.endswith(" reserve"):
                            head = expect_event(events, "HEAD ")
                        expect_event(events, "CLOSE " + head.split()[1])
                    interrupted = partial(port, "reserve")
                    peer = interrupted.getsockname()[1]
                    wait_for_accept(child.pid, port, peer)
                    head = expect_event(events, "HEAD ")
                    while not head.endswith(" reserve"):
                        head = expect_event(events, "HEAD ")
                    print("partial reservation head:", head, flush=True)
                    interrupted.close()
                    wait_for_close(child.pid, port, peer)
                    emit("barrier after partial disconnect", request(port, '{"title":"barrier"}'))
                    reacquire = request(port, '{"title":"retry"}', "reserve")
                    emit("reservation after partial disconnect", reacquire)
                    if reacquire[0] == 201:
                        print("partial reservation released: yes", flush=True)
                    elif reacquire == (429, "reservation busy"):
                        print("partial reservation released: UNQUALIFIED no (429 reservation busy)", flush=True)
                    else:
                        raise RuntimeError(f"unexpected reservation response: {reacquire!r}")
                    with socket.create_connection(("127.0.0.1", port), timeout=3) as idle:
                        wait_for_accept(child.pid, port, idle.getsockname()[1])
                        with partial(port, "hold"):
                            emit("start drain", request(port, '{"title":"control"}', "drain"))
                            expect_event(events, "DRAIN")
                            idle.sendall((f"POST {PATH} HTTP/1.1\r\nHost: localhost\r\nX-Tenant: allowed\r\n"
                                          "Content-Type: application/json\r\nContent-Length: 17\r\nConnection: close\r\n\r\n{\"title\":\"after\"}").encode())
                            wire = b""
                            try:
                                while b"\r\n\r\n" not in wire:
                                    chunk = idle.recv(4096)
                                    if not chunk:
                                        break
                                    wire += chunk
                                    if len(wire) > 65536:
                                        raise RuntimeError("oversized drain response head")
                            except ConnectionResetError:
                                print("drain connection reset", flush=True)
                            print("first request on accepted socket during drain:", repr(wire), flush=True)
                            if b" 201 " in wire.split(b"\r\n", 1)[0]:
                                print("UNQUALIFIED: reactor admitted new work during drain", flush=True)
                finally:
                    if child.poll() is None:
                        child.terminate()
                    try:
                        child.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        child.kill()
                        child.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)


if __name__ == "__main__":
    main()
