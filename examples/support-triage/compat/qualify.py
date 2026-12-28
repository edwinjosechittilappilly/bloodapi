"""Replay the M0 compatibility fixtures; a passing run is not a support claim."""

import argparse
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

import admission_probe
import contract_probe
import core_probe
import lifecycle_probe
import problem_probe
import registration_probe
import stream_probe
import typed_probe
from toolchain import FIXTURE, candidate, download_archive


def replay_core(blood):
    root = FIXTURE.parents[2]
    with tempfile.TemporaryDirectory(prefix="bloodapi-core-") as temp:
        workspace = Path(temp)
        sources = sorted(root.glob("*.blood"))
        for path in (*sources, root / "package.lock"):
            shutil.copyfile(path, workspace / path.name)
        blood("--frozen", "pkg", "fetch", cwd=workspace)
        for path in sources:
            if path.name.endswith("_tests.blood"):
                blood("--frozen", "test", path.name, cwd=workspace)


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
            for probe in (typed_probe, contract_probe, admission_probe, registration_probe, stream_probe, core_probe, problem_probe, lifecycle_probe):
                print(f"\n--- {probe.__name__} ---", flush=True)
                try:
                    probe.probe(blood)
                except Exception as error:
                    error.add_note(f"Harness failed: {probe.__name__}")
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
