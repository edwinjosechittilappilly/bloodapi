"""Replay the M0 compatibility fixtures; a passing run is not a support claim."""

import argparse
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

from toolchain import FIXTURE, build_example, candidate, download_archive, stage_workspace


def replay_fixture(blood, name):
    with tempfile.TemporaryDirectory(prefix=f"bloodapi-{name}-") as temp:
        binary = Path(temp) / "listener"
        blood("--frozen", "build", f"triage_{name}.main", "-o", binary)
        blood("--frozen", "run", f"triage_{name}_check.main", "--", binary)


def replay_stream(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-stream-") as temp:
        listener = Path(temp) / "listener"
        observer = Path(temp) / "observer"
        blood("--frozen", "build", "triage_stream.main", "-o", listener)
        blood("--frozen", "build", "triage_stream_native.main", "-o", observer)
        blood.run_tool(["sh", FIXTURE / "sse_replay.sh", listener, observer], cwd=FIXTURE, scratch=temp, timeout=75)


def replay_live_core(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-live-core-") as temp:
        workspace = Path(temp)
        observer = workspace / "observer"
        blood("--frozen", "build", "triage_core_check.main", "-o", observer)
        listener = build_example(blood, workspace / "typed")
        hello = build_example(blood, workspace / "hello", "examples/hello-ticket", "hello_ticket.main")
        client = workspace / "client"
        blood("--frozen", "build", "hello_ticket.client.main", "-o", client, cwd=hello.parent)
        blood.run_tool(["sh", FIXTURE / "core_check.sh", observer, listener, hello, client], cwd=FIXTURE, scratch=workspace, timeout=150)


def replay_ingress_problem(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-ingress-problem-") as temp:
        workspace = Path(temp)
        listener = build_example(blood, workspace)
        blood.run_tool(["sh", FIXTURE / "problem_check.sh", listener], cwd=FIXTURE, scratch=workspace, timeout=45)


def replay_lifecycle(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-lifecycle-") as temp:
        listener = build_example(
            blood, Path(temp), "examples/support-triage/lifecycle", "support_lifecycle.main",
        )
        blood("--frozen", "run", "triage_lifecycle_check.main", "--", listener)


def replay_core(blood):
    with tempfile.TemporaryDirectory(prefix="bloodapi-core-") as temp:
        workspace = Path(temp)
        stage_workspace(workspace)
        blood("--frozen", "pkg", "fetch", cwd=workspace)
        blood("--frozen", "test", cwd=workspace)


def reject(script, expected, *args, env=None):
    result = subprocess.run(
        [sys.executable, script, *args], cwd=FIXTURE, env=env, capture_output=True, text=True
    )
    if result.returncode == 0 or expected not in result.stderr or result.stdout:
        raise SystemExit(f"expected refusal before compiler execution: {result.stdout}{result.stderr}")
    print(result.stderr.strip(), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="verify and reuse a locally downloaded release archive")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="bloodapi-qualification-") as temp:
        directory = Path(temp)
        archive = args.archive.resolve() if args.archive else download_archive(directory)
        bad = directory / "bad.tar.gz"
        bad.write_bytes(b"not a Blood archive\n")
        reject("toolchain.py", "SHA-256 mismatch", "--archive", bad)
        reject(
            "toolchain.py", "clear ambient Blood settings first", "--archive", archive,
            env=os.environ | {"BLOOD_TOOLCHAIN": "0.0.24"},
        )
        compiler = subprocess.run(["clang", "--version"], check=True, capture_output=True, text=True)
        print(platform.platform(), compiler.stdout.splitlines()[0], sep="\n", flush=True)
        failures = []
        with candidate(archive) as blood:
            for name, probe in (
                ("typed_probe", lambda blood: replay_fixture(blood, "typed")),
                ("contract_probe", lambda blood: replay_fixture(blood, "contract")),
                ("admission_probe", lambda blood: replay_fixture(blood, "admission")),
                ("receive_limits_probe", lambda blood: replay_fixture(blood, "receive_limits")),
                ("registration_probe", lambda blood: replay_fixture(blood, "registration")),
                ("stream_probe", replay_stream),
                ("core_probe", replay_live_core),
                ("problem_probe", replay_ingress_problem),
                ("lifecycle_probe", replay_lifecycle),
            ):
                print(f"\n--- {name} ---", flush=True)
                try:
                    probe(blood)
                except Exception as error:
                    error.add_note(f"Harness failed: {name}")
                    failures.append(error)
            try:
                replay_core(blood)
            except Exception as error:
                error.add_note("Core package replay failed")
                failures.append(error)
        if failures:
            raise ExceptionGroup("M0 harness failures", failures)


if __name__ == "__main__":
    main()
