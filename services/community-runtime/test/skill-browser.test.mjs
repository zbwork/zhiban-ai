import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdtemp, mkdir, readFile, realpath, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// Native acceptance on each desktop platform: the confined skill shell renders with the bundled
// headless shell from Node (ESM import of bundled packages) and from the bundled Python Playwright.
const runtime = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(runtime, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { confineDesktop } = await import(pathToFileURL(join(runtime, 'dist/desktop/confinement.js')));
const { skillRuntime } = await import(pathToFileURL(join(runtime, 'dist/desktop/skill-runtime.js')));
const { desktopEnvironment, desktopShell } = await import(pathToFileURL(join(runtime, 'dist/desktop/platform.js')));
const { runOwnedCommand } = await import(pathToFileURL(join(runtime, 'dist/desktop/process.js')));

const browserDir = join(runtime, 'native', `ms-playwright-${process.platform}-${process.arch}`);
const pythonDir = join(runtime, 'native', `python-${process.platform}-${process.arch}`);
const ready = ['darwin', 'win32'].includes(process.platform) && existsSync(browserDir);

async function shell(workspace, command) {
  const rt = skillRuntime(runtime);
  const argv = confineDesktop(desktopShell(command), {
    readOnly: [workspace, join(runtime, 'node_modules'), ...rt.readOnly], readWrite: [workspace],
    brokerPort: 34567, network: false, skillBrowser: rt.browser,
  });
  return runOwnedCommand(argv, { cwd: workspace, env: rt.environment({ ...desktopEnvironment(workspace), NODE_PATH: join(runtime, 'node_modules') }), timeoutMs: 120_000, signal: AbortSignal.timeout(130_000) });
}

test('confined skill shell renders with the bundled browser from Node ESM and Python', { skip: !ready && 'bundled browser not prepared for this platform', timeout: 300_000 }, async () => {
  const root = await realpath(await mkdtemp(join(tmpdir(), 'community-skill-browser-')));
  const workspace = join(root, 'workspace');
  await mkdir(workspace);
  try {
    assert.equal(skillRuntime(runtime).browser, true);
    await writeFile(join(workspace, 'render.mjs'), `
      import pptxgen from 'pptxgenjs';
      import { PDFDocument } from 'pdf-lib';
      import { chromium } from 'playwright';
      const browser = await chromium.launch();
      const page = await browser.newPage({ viewport: { width: 1280, height: 720 } });
      await page.setContent('<h1 style="font:64px sans-serif">销售额 1860 万元</h1>');
      await page.screenshot({ path: 'shot.png' });
      const pdf = await PDFDocument.load(await page.pdf());
      await browser.close();
      process.stdout.write(JSON.stringify({ pptx: typeof pptxgen, pages: pdf.getPageCount() }));
    `);
    const node = await shell(workspace, 'node render.mjs');
    assert.equal(node.code, 0, node.stderr);
    assert.deepEqual(JSON.parse(node.stdout.trim().split('\n').at(-1)), { pptx: 'function', pages: 1 });
    assert.equal((await readFile(join(workspace, 'shot.png'))).subarray(1, 4).toString(), 'PNG');

    if (existsSync(pythonDir)) {
      await writeFile(join(workspace, 'render.py'), [
        'from playwright.sync_api import sync_playwright',
        'with sync_playwright() as p:',
        '    b = p.chromium.launch(); g = b.new_page(); g.set_content("<p>py-ok</p>")',
        '    print(g.text_content("p")); b.close()',
      ].join('\n'));
      const python = await shell(workspace, `${process.platform === 'win32' ? 'python' : 'python3'} render.py`);
      assert.equal(python.code, 0, python.stderr);
      assert.match(python.stdout, /py-ok/);
      if (process.platform === 'win32') {
        const alias = await shell(workspace, 'python3 render.py');
        assert.equal(alias.code, 0, alias.stderr);
        assert.match(alias.stdout, /py-ok/);
      }
    }
  } finally { await rm(root, { recursive: true, force: true, maxRetries: 3, retryDelay: 200 }); }
});
