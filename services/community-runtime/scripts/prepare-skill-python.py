#!/usr/bin/env python3
"""Prepare a relocatable Python distribution for the requested build architecture.

Requires uv on the build host only. Keeps interpreter/package licenses in the bundle.
Usage: python3 services/community-runtime/scripts/prepare-skill-python.py [--arch arm64|x64]
"""
import argparse
import json
import platform
import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
system = {'Darwin': 'darwin', 'Windows': 'win32'}.get(platform.system())
arch = {'arm64': 'arm64', 'aarch64': 'arm64', 'x86_64': 'x64', 'AMD64': 'x64'}.get(platform.machine())
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--arch', choices=('arm64', 'x64'), default=arch)
arch = parser.parse_args().arch
if not system or not arch:
    raise SystemExit('Unsupported skill runtime build platform')
uv = shutil.which('uv')
if not uv:
    raise SystemExit('Install uv on the build host first')
target = root / 'native' / f'python-{system}-{arch}'
if target.exists():
    raise SystemExit(f'Runtime already exists: {target}; retain it or explicitly remove it before rebuilding')
with tempfile.TemporaryDirectory(prefix='zhiban-python-build-') as directory:
    machine = 'x86_64' if arch == 'x64' else 'aarch64'
    uv_system = 'macos' if system == 'darwin' else 'windows'
    interpreter = f'cpython-3.12.12-{uv_system}-{machine}'
    subprocess.run([uv, 'python', 'install', interpreter, '--install-dir', directory, '--no-bin'], check=True)
    source, = Path(directory).glob('cpython-*')
    shutil.copytree(source, target, symlinks=True)
python = target / ('python.exe' if system == 'win32' else 'bin/python3')
actual_machine = subprocess.check_output([str(python), '-c', 'import platform; print(platform.machine())'], text=True).strip().lower()
expected_machines = {'arm64': {'arm64', 'aarch64'}, 'x64': {'x86_64', 'amd64'}}
if actual_machine not in expected_machines[arch]:
    raise SystemExit(f'Expected {arch} Python, got {actual_machine}: {python}')
if system == 'win32':
    shutil.copy2(python, target / 'python3.exe')
subprocess.run([uv, 'pip', 'install', '--break-system-packages', '--python', str(python), '-r', str(root / 'scripts/skill-python-requirements.txt')], check=True)
subprocess.run([str(python), '-c', 'import openpyxl, pptx, lxml, PIL, fitz, fontTools, uharfbuzz, pathops, yaml, flask, playwright.sync_api; print("skill-runtime-ok")'], check=True)
if system == 'win32':
    subprocess.run([str(target / 'python3.exe'), '-c', 'import pptx, fitz, playwright.sync_api; print("skill-python3-alias-ok")'], check=True)
(target / 'zhiban-runtime.json').write_text(json.dumps({'python': '3.12.12', 'platform': system, 'arch': arch}) + '\n')
