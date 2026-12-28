"""Build and exercise two typed operations and their derived schemas."""

import http.client
import json
from pathlib import Path
import tempfile

from stream_probe import process
from typed_probe import expect_event


def probe(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-registration-") as temp:
        binary = Path(temp) / "listener"
        blood("--frozen", "build", "triage_registration.main", "-o", binary)
        with process([str(binary)]) as (_, events):
            assert expect_event(events, "OP ") == "OP create Receipt"
            assert expect_event(events, "OP ") == "OP read Ticket"
            for marker, fields in (("INTAKE", {"title": "string"}), ("RECEIPT", {"accepted": "boolean"}),
                                   ("TICKET", {"id": "integer", "title": "string"})):
                schema = json.loads(expect_event(events, marker + " ").split(" ", 1)[1])
                assert schema["type"] == "object" and set(schema["required"]) == fields.keys()
                assert {key: value["type"] for key, value in schema["properties"].items()} == fields
            port = int(expect_event(events, "PORT ").split()[1])
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
            try:
                conn.request("POST", "/tickets/42", '{"title":"help"}', {"Content-Type": "application/json"})
                response = conn.getresponse()
                assert response.status == 201 and json.loads(response.read()) == {"accepted": True}
                conn.request("GET", "/tickets/42")
                response = conn.getresponse()
                assert response.status == 200 and json.loads(response.read()) == {"id": 42, "title": "support"}
            finally:
                conn.close()
            print("PASS two operations share a path with distinct methods, DTO schemas and replies")
