"""Verify a narrow typed ticket guard before committing a reply to the wire."""

import argparse
import http.client
import json
from pathlib import Path
import tempfile

from stream_probe import process
from toolchain import candidate
from typed_probe import PATH, expect_event


def request(port, body, path=PATH):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        connection.request("POST", path, body=body, headers={
            "Content-Type": "application/json", "X-Tenant": "support",
        })
        reply = connection.getresponse()
        return reply.status, reply.getheader("Content-Type"), reply.read()
    finally:
        connection.close()


def expect_problem(result, status):
    actual, media_type, body = result
    assert (actual, media_type) == (status, "application/problem+json"), result
    payload = json.loads(body)
    assert payload["status"] == status and set(payload) == {"title", "status"}, result


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-contract-") as temp:
        binary = Path(temp) / "listener"
        blood("--frozen", "build", "triage_contract.main", "-o", binary)
        with process([str(binary)]) as (_, events):
            port = int(expect_event(events, "PORT ").split()[1])
            assert request(port, b'{', '/missing')[0] == 404
            malformed = request(port, b'{"title":SECRET}')
            expect_problem(malformed, 400)
            assert b"SECRET" not in malformed[2]
            expect_problem(request(port, b'{"title":42}'), 422)
            expect_problem(request(port, b'{"title":""}'), 500)
            for count, (body, title) in enumerate(((b'{"title":" "}', " "), (br'{"title":"\u00e9"}', "é")), 2):
                status, media_type, payload = request(port, body)
                assert (status, media_type) == (201, "application/json")
                assert json.loads(payload) == {
                    "id": 42, "title": title, "tenant": "support", "priority": 2, "calls": count,
                }
            print("PASS malformed JSON 400, typed input 422, redacted invalid output 500, valid DTO 201")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        probe(blood)


if __name__ == "__main__":
    main()
