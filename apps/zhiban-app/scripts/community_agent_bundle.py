"""Assemble only the community CLI host, its tool worker and their static assets."""
import json
import shutil
import subprocess


def compile_community(node, dependencies, source, output, env):
    # Leave npm imports external. Workers resolve their own packages and use
    # import.meta.url relative to dist/desktop to find sandbox and Office assets.
    entries = [str(source / 'src/desktop' / name) for name in ('community.ts', 'office-worker.ts')]
    script = """require('esbuild').buildSync({
      entryPoints: JSON.parse(process.argv[1]), outdir: process.argv[2],
      bundle: true, packages: 'external', platform: 'node', target: 'node24', format: 'esm'
    })"""
    subprocess.run([str(node), '-e', script, json.dumps(entries), str(output / 'desktop')],
                   cwd=dependencies, env=env, check=True)


def copy_community_assets(assets, target):
    shutil.copytree(assets / 'desktop-skills', target / 'desktop-skills')
    shutil.copytree(assets / 'optional', target / 'optional')
    bridge = target / 'bridge'
    bridge.mkdir()
    for name in ('esm-module-root.mjs', 'local-tool-errors.json', 'local-vision.cjs',
                 'vision-dependencies.cjs', 'windows-broker.cjs'):
        shutil.copy2(assets / 'bridge' / name, bridge / name)


def omit_optional_payload(directory, names):
    directory = str(directory)
    if directory.replace('\\', '/').endswith('/node_modules'):
        # office_read disables OCR. officeparser imports Tesseract only for OCR.
        return [name for name in names if name in ('tesseract.js', 'tesseract.js-core')]
    return []


def reject_bundled_engines(helper):
    lock = json.loads((helper / 'package-lock.json').read_text(encoding='utf-8'))
    for path in lock['packages']:
        if any(blocked in path for blocked in ('/@deepseek-ai/dsh', '/@deepseek-ai/libreoffice-kit', '/@openai/codex')):
            raise RuntimeError(f'Unexpected bundled engine dependency: {path}')
    for pattern in ('node_modules/@deepseek-ai/dsh*', 'node_modules/@openai/codex*',
                    'native/codex', 'assets/bridge/codex-*.mjs', 'assets/bridge/dsh-*.mjs'):
        if any(helper.glob(pattern)):
            raise RuntimeError(f'Unexpected bundled engine in {pattern}')


def check_community_bundle(node, helper, env, timeout):
    reject_bundled_engines(helper)
    for pattern in ('native/python-*', 'native/ms-playwright-*', 'node_modules/@deepseek-ai/libreoffice-kit*',
                    'node_modules/tesseract.js', 'node_modules/tesseract.js-core'):
        if any(helper.glob(pattern)):
            raise RuntimeError(f'Optional component included in the installer: {pattern}')
    report = json.loads(subprocess.check_output(
        [str(node), str(helper / 'dist/desktop/community.js'), '--self-check'],
        cwd=helper, env=env, stdin=subprocess.DEVNULL, timeout=timeout))
    checks = report['checks']
    failed = [key for key in ('node', 'office', 'isolation') if checks.get(key) is not True]
    if failed:
        raise RuntimeError('Community runtime check failed: ' + ', '.join(failed))
    return checks
