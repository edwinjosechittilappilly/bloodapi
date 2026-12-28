"""Validate the live operation description and exercise its generated Python client."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile

from jsonschema import Draft202012Validator
from openapi_spec_validator import validate


def main():
    document_path, port = sys.argv[1:]
    document = json.loads(Path(document_path).read_text())
    validate(document)
    with tempfile.TemporaryDirectory(prefix="bloodapi-generated-client-") as temp:
        generator = Path(sys.executable).with_name("openapi-python-client")
        out = Path(temp) / "client"
        subprocess.run([
            generator, "generate", "--path", document_path, "--meta", "none", "--output-path", out,
        ], check=True)
        sys.path.insert(0, str(out.parent))
        from client import Client
        from client.api.default import create
        from client.models.create_body import CreateBody

        with Client(base_url=f"http://127.0.0.1:{port}") as client:
            schemas = document["paths"]["/tickets/{id}"]["post"]["responses"]
            ok = create.sync_detailed(42, client=client, priority=2, x_tenant="demo", body=CreateBody(title="Printer jam"))
            assert ok.status_code == 201 and ok.parsed.to_dict() == {
                "id": 42, "title": "Printer jam", "priority": 2, "tenant": "demo",
            }
            Draft202012Validator(schemas["201"]["content"]["application/json"]["schema"]).validate(json.loads(ok.content))
            bad = create.sync_detailed(42, client=client, priority=2, x_tenant="demo", body=CreateBody(title=42))
            assert bad.status_code == 422
            Draft202012Validator(schemas["422"]["content"]["application/problem+json"]["schema"]).validate(json.loads(bad.content))
            assert bad.parsed.to_dict()["errors"] == [{"code": "invalid_type", "pointer": "/title"}]
    print("PASS independent OpenAPI validator and generated Python client over loopback")


if __name__ == "__main__":
    main()
