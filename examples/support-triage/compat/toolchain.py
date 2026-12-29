"""Run a Blood compatibility probe with a verified release and fresh caches."""

import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


FIXTURE = Path(__file__).resolve().parent
ROOT = FIXTURE.parents[2]
BOOTSTRAP = ROOT / "tools" / "blood-candidate.sh"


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

        def blood(*args, cwd=fixture, **kwargs):
            return subprocess.run([compiler, *args], check=True, cwd=cwd, env=environment, **kwargs)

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
