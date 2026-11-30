import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
const worker = join(root, 'dist/desktop/office-worker.js');
const { PDFDocument } = createRequire(join(root, 'package.json'))('pdf-lib');

test('Windows package search metadata does not grant access to sibling files', { skip: process.platform !== 'win32' }, async () => {
  const { confineWindows } = await import(pathToFileURL(join(root, 'dist/desktop/confinement.js')));
  const cwd = await mkdtemp(join(tmpdir(), 'zhiban-office-grants-'));
  try {
    const allowed = join(cwd, 'parser');
    await mkdir(allowed);
    await writeFile(join(allowed, 'index.js'), 'parser');
    await writeFile(join(cwd, 'unrelated.txt'), 'unrelated');
    const script = `const fs=require('node:fs'), assert=require('node:assert/strict');
      assert.ok(fs.statSync('.').isDirectory());
      assert.equal(fs.readFileSync('parser/index.js','utf8'),'parser');
      assert.throws(()=>fs.readFileSync('unrelated.txt'), { code: /^(EACCES|EPERM)$/ });`;
    const [exe, ...args] = confineWindows([process.execPath, '-e', script], {
      readOnly: [allowed], directoryMetadata: [cwd], readWrite: [], brokerPort: 34567,
    });
    const result = spawnSync(exe, args, { cwd, encoding: 'utf8', timeout: 30000 });
    assert.equal(result.status, 0, result.stderr);
  } finally {
    await rm(cwd, { recursive: true, force: true });
  }
});

test('Office worker returns document contents, empty PDF status and paginated text', async () => {
  const cwd = await mkdtemp(join(tmpdir(), 'zhiban-office-read-'));
  function invoke(operation, args) {
    const result = spawnSync(process.execPath, [worker], {
      cwd, input: JSON.stringify({ operation, args }), encoding: 'utf8', timeout: 30000,
    });
    assert.equal(result.status, 0, result.stderr);
    return JSON.parse(result.stdout);
  }
  try {
    for (const [kind, contents] of [
      ['docx', { paragraphs: ['示例段落'] }],
      ['pptx', { slides: [{ title: '一页', bullets: ['示例段落'] }] }],
      ['xlsx', { sheets: [{ name: '题库', headers: ['题目'], rows: [['示例段落']] }] }],
    ]) {
      const path = '样本.' + kind;
      const args = { kind, path, ...contents };
      if (kind !== 'xlsx') args.title = '标题';
      invoke('create', args);
      assert.ok(invoke('read', { path }).text.includes('示例段落'), kind);
    }
    const doc = await PDFDocument.create();
    const page = doc.addPage();
    await writeFile(join(cwd, 'blank.pdf'), await doc.save());
    assert.equal(invoke('read', { path: 'blank.pdf' }).requires_ocr, true);
    page.drawText('pdf-content');
    await writeFile(join(cwd, 'text.pdf'), await doc.save());
    assert.ok(invoke('read', { path: 'text.pdf' }).text.includes('pdf-content'));
    for (const [path, encoding] of [['说明.md', 'utf8'], ['内容.txt', 'utf16le']]) {
      const text = '正文'.repeat(150);
      await writeFile(join(cwd, path), '\ufeff' + text, encoding);
      const first = invoke('read', { path, max_chars: 100 });
      const rest = invoke('read', { path, offset: 100 });
      assert.equal(first.truncated, true);
      assert.equal(rest.truncated, false);
      assert.equal(first.text + rest.text, text);
    }
    await writeFile(join(cwd, '旧编码.txt'), Buffer.from([0xd6, 0xd0, 0xce, 0xc4]));
    assert.equal(invoke('read', { path: '旧编码.txt' }).text, '中文');
  } finally {
    await rm(cwd, { recursive: true, force: true });
  }
});
