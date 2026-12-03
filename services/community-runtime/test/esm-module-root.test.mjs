import test from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const packageRoot = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(packageRoot, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const run = promisify(execFile);

test('skill ESM scripts resolve bundled packages but keep local resolution first', async () => {
  const root = await mkdtemp(join(tmpdir(), 'community-esm-root-'));
  try {
    const bundled = join(root, 'bundled');
    for (const [dir, value] of [[join(bundled, 'node_modules/shared-dep'), 'bundled'], [join(root, 'skill/node_modules/shared-dep'), 'local'], [join(bundled, 'node_modules/only-bundled'), 'only']]) {
      await mkdir(dir, { recursive: true });
      await writeFile(join(dir, 'package.json'), JSON.stringify({ name: 'x', type: 'module', exports: './index.js' }));
      await writeFile(join(dir, 'index.js'), `export default ${JSON.stringify(value)};`);
    }
    await writeFile(join(root, 'skill/script.mjs'), "import a from 'shared-dep'; import b from 'only-bundled'; console.log(a, b);");
    const hook = pathToFileURL(join(packageRoot, 'assets/bridge/esm-module-root.mjs')).href;
    const { stdout } = await run(process.execPath, [join(root, 'skill/script.mjs')], { env: { PATH: process.env.PATH, READYAGENT_MODULE_ROOT: join(bundled, 'node_modules'), NODE_OPTIONS: `--import="${hook}"` } });
    assert.equal(stdout.trim(), 'local only');
    // Missing relative imports still fail normally.
    await writeFile(join(root, 'skill/bad.mjs'), "import './missing.mjs';");
    await assert.rejects(run(process.execPath, [join(root, 'skill/bad.mjs')], { env: { PATH: process.env.PATH, READYAGENT_MODULE_ROOT: join(bundled, 'node_modules'), NODE_OPTIONS: `--import="${hook}"` } }), /ERR_MODULE_NOT_FOUND/);
  } finally { await rm(root, { recursive: true, force: true }); }
});
