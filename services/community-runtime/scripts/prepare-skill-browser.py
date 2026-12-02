#!/usr/bin/env python3
"""Fetch the pinned Playwright Chromium headless shell used by skill rendering.

Node playwright (package.json) and Python playwright==1.63.0 (skill-python-requirements.txt)
both resolve chromium-headless-shell revision 1243, so one browser directory serves both.
Usage: python3 services/community-runtime/scripts/prepare-skill-browser.py [--platform darwin|win32] [--arch arm64|x64]
Defaults to the build host. The archive is verified against the digest below before extraction.
"""
import argparse
import hashlib
import platform as host
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

REVISION = "1243"
VERSION = "153.0.8010.12"
# Verified archives only (SHA-256 of the CDN zip). Directory names follow Playwright's registry.
ARCHIVES = {
    ("darwin", "arm64"): ("mac-arm64", "89d80a6d26ccd0ccfd51e22d9e1297283862af2b0cd91dce07459b35ca0059f2"),
    ("darwin", "x64"): ("mac-x64", "5c2eaa1aad62111bb5a70dd0889dd3093f3142277b8f78957a238257ee85f009"),
    ("win32", "x64"): ("win64", "7aec872f3090e639c4237467624ea863c20fe2878914c93a6556bdbb52aa6c4c"),
}


def extract(archive: Path, destination: Path) -> None:
    """ditto keeps macOS metadata; elsewhere restore the zip's Unix modes (executables)."""
    if sys.platform == "darwin":
        subprocess.run(["/usr/bin/ditto", "-x", "-k", str(archive), str(destination)], check=True)
        return
    with zipfile.ZipFile(archive) as source:
        for entry in source.infolist():
            target = destination / entry.filename
            if not target.resolve().is_relative_to(destination.resolve()):
                raise SystemExit(f"Unsafe archive entry: {entry.filename}")
            source.extract(entry, destination)
            mode = entry.external_attr >> 16
            if mode and not entry.is_dir() and sys.platform != "win32":
                target.chmod(stat.S_IMODE(mode))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--platform", default={"Darwin": "darwin", "Windows": "win32"}.get(host.system()), choices=["darwin", "win32"])
    parser.add_argument("--arch", default={"arm64": "arm64", "aarch64": "arm64", "x86_64": "x64", "AMD64": "x64"}.get(host.machine()), choices=["arm64", "x64"])
    args = parser.parse_args()
    if (args.platform, args.arch) not in ARCHIVES:
        raise SystemExit(f"No verified headless shell digest for {args.platform}-{args.arch}")
    name, expected = ARCHIVES[(args.platform, args.arch)]
    root = Path(__file__).resolve().parents[1]
    target = root / "native" / f"ms-playwright-{args.platform}-{args.arch}" / f"chromium_headless_shell-{REVISION}"
    if (target / "INSTALLATION_COMPLETE").is_file():
        raise SystemExit(f"Browser already prepared: {target}")
    url = f"https://cdn.playwright.dev/builds/cft/{VERSION}/{name}/chrome-headless-shell-{name}.zip"
    with tempfile.TemporaryDirectory(prefix="zhiban-skill-browser-") as directory:
        archive = Path(directory) / "shell.zip"
        curl = "curl.exe" if sys.platform == "win32" else "/usr/bin/curl"
        subprocess.run([curl, "--fail", "--location", "--proto", "=https", "--retry", "3", "--output", str(archive), url], check=True)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        if digest != expected:
            raise SystemExit(f"Headless shell checksum mismatch: {digest}")
        stage = Path(directory) / "stage"
        stage.mkdir()
        extract(archive, stage)
        if not (stage / f"chrome-headless-shell-{name}").is_dir():
            raise SystemExit("Unexpected headless shell archive layout")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.rmtree(target, ignore_errors=True)
        shutil.move(str(stage), str(target))
    (target / "INSTALLATION_COMPLETE").touch()
    print(f"skill-browser-ok {target}")


if __name__ == "__main__":
    main()
