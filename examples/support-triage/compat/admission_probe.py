"""Check application admission and completed-body ownership on the pinned listener."""

import argparse
import http.client
import json
from pathlib import Path
import socket
import tempfile

from stream_probe import process
from toolchain import candidate
from typed_probe import PATH, expect_event, partial, request, wait_for_accept, wait_for_close


def read_reply(sock):
    with http.client.HTTPResponse(sock) as response:
        response.begin()
        return response.status, response.getheader("Connection"), json.loads(response.read())


def expect_ticket(port, entries):
    status, body = request(port, '{"title":"support"}')
    assert status == 201 and json.loads(body)["calls"] == entries, (status, body)


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-admission-") as temp:
        binary = Path(temp) / "listener"
        blood("--frozen", "build", "triage_admission.main", "-o", binary)
        with process([str(binary)]) as (child, events):
            port = int(expect_event(events, "PORT ").split()[1])
            expect_ticket(port, 1)
            expect_event(events, "WORK ")
            with partial(port, "allowed") as interrupted:
                peer = interrupted.getsockname()[1]
                wait_for_accept(child.pid, port, peer)
                expect_ticket(port, 2)
                expect_event(events, "WORK ")
            wait_for_close(child.pid, port, peer)
            assert request(port, '{"title":3}')[0] == 422
            expect_event(events, "WORK ")
            expect_ticket(port, 3)
            expect_event(events, "WORK ")
            print("PASS partial body does not take an execution slot; invalid completed input releases its slot")

            with socket.create_connection(("127.0.0.1", port), timeout=3) as idle:
                wait_for_accept(child.pid, port, idle.getsockname()[1])
                with partial(port, "allowed") as admitted:
                    assert request(port, '{}', "drain")[0] == 200
                    expect_event(events, "DRAIN")
                    idle.sendall(
                        (f"POST {PATH} HTTP/1.1\r\nHost: localhost\r\nX-Tenant: allowed\r\n"
                         "Content-Type: application/json\r\nContent-Length: 16\r\nExpect: 100-continue\r\n\r\n").encode()
                    )
                    status, connection, problem = read_reply(idle)
                    assert status == 503 and connection == "close" and problem["status"] == 503, (status, connection, problem)
                    assert idle.recv(1) == b""
                    admitted.sendall(b'"title":"admitted"}'.ljust(99))
                    status, _, ticket = read_reply(admitted)
                    assert status == 201 and ticket["calls"] == 4 and ticket["title"] == "admitted", (status, ticket)
            assert child.wait(timeout=4) == 0
            print("PASS previously admitted work finishes; late head receives closed 503 without service entry")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)


if __name__ == "__main__":
    main()
