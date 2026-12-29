"""Run a Blood compatibility probe with a verified release and fresh caches."""

import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import platform
import queue
import re
import shutil
import signal
import socket
import subprocess
import tempfile
import threading
import time


FIXTURE = Path(__file__).resolve().parent
ROOT = FIXTURE.parents[2]
BOOTSTRAP = ROOT / "tools" / "blood-candidate.sh"


@contextmanager
def process(command, *, capture_stdout=False, env=None):
    child = subprocess.Popen(
        command, stdout=subprocess.PIPE if capture_stdout else subprocess.DEVNULL,
        stderr=subprocess.STDOUT if capture_stdout else subprocess.PIPE, text=True, env=env,
    )
    output = child.stdout if capture_stdout else child.stderr
    lines = queue.Queue()

    def collect():
        for line in output:
            lines.put(line.rstrip())

    thread = threading.Thread(target=collect, daemon=True)
    thread.start()
    try:
        yield child, lines
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(timeout=2)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=2)
        thread.join(timeout=2)
        output.close()


def owns_listener(pid, port):
    if platform.system() == "Linux":
        sockets = set()
        for fd in Path(f"/proc/{pid}/fd").iterdir():
            try:
                sockets.add(os.readlink(fd))
            except FileNotFoundError:
                pass
        for row in Path("/proc/net/tcp").read_text().splitlines()[1:]:
            fields = row.split()
            if fields[1] == f"0100007F:{port:04X}" and fields[3] == "0A":
                return f"socket:[{fields[9]}]" in sockets
        return False
    result = subprocess.run(
        ["lsof", "-nP", "-a", "-p", str(pid), f"-iTCP@127.0.0.1:{port}", "-sTCP:LISTEN"],
        capture_output=True, text=True, timeout=2,
    )
    return result.returncode == 0 and "(LISTEN)" in result.stdout


@contextmanager
def nginx(directory, upstream, configure):
    end = time.monotonic() + 15
    while time.monotonic() < end:
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
        config = directory / "nginx.conf"
        error_log = directory / "error.log"
        error_log.unlink(missing_ok=True)
        config.write_text(configure(directory, upstream, port))
        with process(["nginx", "-p", str(directory) + "/", "-c", str(config), "-g", "daemon off;"]) as (proxy, logs):
            while time.monotonic() < end and proxy.poll() is None:
                try:
                    pid = int((directory / "nginx.pid").read_text().strip())
                    if pid == proxy.pid and owns_listener(proxy.pid, port):
                        yield port
                        return
                except (FileNotFoundError, ProcessLookupError, ValueError):
                    pass
                time.sleep(0.05)
            errors = error_log.read_text() if error_log.exists() else ""
            if "Address already in use" not in errors:
                raise AssertionError(f"nginx failed to own loopback listener: {errors}; stderr={list(logs.queue)}")
    raise AssertionError("nginx could not bind an uncontended loopback port within 15s")


def stage_workspace(workspace, example=None):
    for name in ("package.blood", "package.lock"):
        shutil.copyfile(ROOT / name, workspace / name)
    shutil.copytree(ROOT / "src", workspace / "src")
    config = (ROOT / "workspace.blood").read_text()
    if example:
        config = config.replace('members: ["."]', f'members: [".", "{example}"]')
        source = ROOT / example
        target = workspace / example
        target.mkdir(parents=True)
        for path in source.glob("*.blood"):
            if path.name != "package.blood":
                shutil.copyfile(path, target / path.name)
        # Keep the published pin in the example; test the current library in this staged workspace.
        manifest = (source / "package.blood").read_text()
        manifest = re.sub(r'^    toolchain: "[^"]+"\n|^    grants: \[\n(?:        [^\n]+\n)+    \]\n', "", manifest, flags=re.M)
        manifest, replaced = re.subn(r'(Dep \{ name: "bloodapi", )source: \.Git \{[^}]+\}, ', r"\1", manifest)
        if replaced != 1:
            raise ValueError(f"expected one pinned BloodAPI dependency in {source / 'package.blood'}")
        (target / "package.blood").write_text(manifest)
    (workspace / "workspace.blood").write_text(config)


def build_example(blood, workspace, example="examples/support-triage/typed-http", entrypoint="support_triage.main"):
    workspace.mkdir(parents=True, exist_ok=True)
    stage_workspace(workspace, example)
    binary = workspace / "triage"
    blood("--frozen", "pkg", "fetch", cwd=workspace)
    blood("--frozen", "build", entrypoint, "-o", binary, cwd=workspace)
    return binary


def bootstrap(*args):
    result = subprocess.run(["sh", BOOTSTRAP, *args], capture_output=True, text=True)
    if result.returncode:
        raise SystemExit(result.stderr.rstrip())
    return result.stdout.rstrip()


def download_archive(directory):
    name = bootstrap("name")
    archive = directory / name
    url = f"https://github.com/anomalyco/blood/releases/download/{bootstrap('tag')}/{name}"
    subprocess.run(
        ["curl", "--fail", "--silent", "--show-error", "--location",
         "--connect-timeout", "15", "--max-time", "180", "--output", archive, url],
        check=True,
    )
    return archive


class Candidate:
    def __init__(self, compiler, environment, fixture):
        self.compiler = compiler
        self.environment = environment
        self.fixture = fixture

    def __call__(self, *args, cwd=None, **kwargs):
        return subprocess.run(
            [self.compiler, *args], check=True, cwd=cwd or self.fixture, env=self.environment, **kwargs
        )

    def run_tool(self, command, *, cwd, scratch, timeout):
        with tempfile.TemporaryDirectory(dir=scratch, prefix="tool-") as tmp, subprocess.Popen(
            command, cwd=cwd, env=self.environment | {"BLOOD": str(self.compiler), "TMPDIR": tmp},
            start_new_session=True,
        ) as child:
            try:
                code = child.wait(timeout=timeout)
            except (subprocess.TimeoutExpired, KeyboardInterrupt):
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                raise
        if code:
            raise subprocess.CalledProcessError(code, command)


@contextmanager
def candidate(archive=None, fixture=FIXTURE):
    overrides = sorted(key for key in os.environ if key.startswith("BLOOD_"))
    if overrides:
        raise SystemExit(f"clear ambient Blood settings first: {', '.join(overrides)}")
    name = bootstrap("name")
    version = bootstrap("tag").removeprefix("v")
    manifest = fixture / "package.blood"
    pinned = re.findall(r'^\s*toolchain:\s*"([^"]+)"\s*,?\s*$', manifest.read_text(), re.MULTILINE)
    if pinned != [version]:
        raise SystemExit(f"fixture manifest toolchain must be exactly {version}")
    lock = fixture / "package.lock"
    locked = lock.read_bytes()
    with tempfile.TemporaryDirectory(prefix="bloodapi-compat-") as temp:
        work = Path(temp)
        if archive is None:
            archive = download_archive(work)
        else:
            archive = Path(shutil.copyfile(archive, work / name))
        print(bootstrap("verify", archive), flush=True)

        install = work / "toolchain"
        install.mkdir()
        subprocess.run(["tar", "-xzf", archive, "-C", install], check=True)
        compiler = install / "blood"
        store = install / "std-store"
        if not compiler.is_file() or not (store / "sysroot.k2").is_file():
            raise SystemExit("verified archive lacks the compiler or bundled standard-library store")
        environment = os.environ | {
            "BLOOD_TOOLCHAIN": "local",
            "BLOOD_TOOLCHAIN_AUTO": "0",
            "BLOOD_PKG_OFFICIAL_REPO": "https://github.com/anomalyco/blood.git",
            "BLOOD_PKG_CACHE": str(work / "packages"),
            "BLOOD_CACHE_DIR": str(work / "build-cache"),
            "BLOOD_STD_STORE": str(store),
        }

        blood = Candidate(compiler, environment, fixture)

        reported = blood("--version", capture_output=True, text=True).stdout.strip()
        if reported.split()[:2] != ["blood", version]:
            raise SystemExit(f"unexpected Blood version: {reported}")
        print(reported, flush=True)
        staging = work / "manifest"
        staging.mkdir()
        shutil.copyfile(manifest, staging / "package.blood")
        staged_lock = staging / "package.lock"
        staged_lock.write_bytes(locked)
        subprocess.run([compiler, "pkg", "fetch"], check=True, cwd=staging, env=environment)
        if staged_lock.read_bytes() != locked:
            raise SystemExit("package fetch changed the pinned lock")
        try:
            blood("pkg", "fetch", "--frozen")
            yield blood
        finally:
            if lock.read_bytes() != locked:
                raise SystemExit("package.lock changed during a frozen probe")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="verify and reuse a locally downloaded release archive")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="optional Blood command after --")
    args = parser.parse_args()
    with candidate(args.archive) as blood:
        command = args.command[1:] if args.command[:1] == ["--"] else args.command
        if command:
            blood("--frozen", *command)


if __name__ == "__main__":
    main()
