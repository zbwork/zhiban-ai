#!/usr/bin/env python3
"""Prepare a relocatable Python distribution for the current build architecture.

Requires uv on the build host only. Keeps interpreter/package licenses in the bundle.
Usage: python3 services/dsh-runtime/scripts/prepare-skill-python.py
"""
import json
import platform
import shutil
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
system = {'Darwin': 'darwin', 'Windows': 'win32'}.get(platform.system())
arch = {'arm64': 'arm64', 'aarch64': 'arm64', 'x86_64': 'x64', 'AMD64': 'x64'}.get(platform.machine())
if not system or not arch:
    raise SystemExit('Unsupported skill runtime build platform')
uv = shutil.which('uv')
if not uv:
    raise SystemExit('Install uv on the build host first')
target = root / 'native' / f'python-{system}-{arch}'
if target.exists():
    raise SystemExit(f'Runtime already exists: {target}; retain it or explicitly remove it before rebuilding')
with tempfile.TemporaryDirectory(prefix='zhiban-python-build-') as directory:
    subprocess.run([uv, 'python', 'install', '3.12.12', '--install-dir', directory, '--no-bin'], check=True)
    source, = Path(directory).glob('cpython-*')
    shutil.copytree(source, target, symlinks=True)
python = target / ('python.exe' if system == 'win32' else 'bin/python3')
if system == 'win32':
    shutil.copy2(python, target / 'python3.exe')
subprocess.run([uv, 'pip', 'install', '--break-system-packages', '--python', str(python), '-r', str(root / 'scripts/skill-python-requirements.txt')], check=True)
subprocess.run([str(python), '-c', 'import pptx, lxml, PIL, fitz, fontTools, uharfbuzz, pathops, yaml, flask, playwright.sync_api; print("skill-runtime-ok")'], check=True)
if system == 'win32':
    subprocess.run([str(target / 'python3.exe'), '-c', 'import pptx, fitz, playwright.sync_api; print("skill-python3-alias-ok")'], check=True)
(target / 'zhiban-runtime.json').write_text(json.dumps({'python': '3.12.12', 'platform': system, 'arch': arch}) + '\n')
