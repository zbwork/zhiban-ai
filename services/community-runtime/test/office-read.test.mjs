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
  const cwd = await mkdtemp(join(tmpdir(), 'readyagent-office-grants-'));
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
  const cwd = await mkdtemp(join(tmpdir(), 'readyagent-office-read-'));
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

const require = createRequire(join(root, 'package.json'));

async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), 'office-read-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  return dir;
}

function read(dir, path, options = {}) {
  const proc = spawnSync(process.execPath, [join(root, 'dist/desktop/office-worker.js')], {
    cwd: dir, encoding: 'utf8', input: JSON.stringify({ operation: 'read', args: { path, ...options } }),
  });
  assert.equal(proc.status, 0, proc.stderr);
  return JSON.parse(proc.stdout);
}

test('TXT and both Markdown extensions support exact paged text', async t => {
  const dir = await fixture(t);
  const text = '# 数据\n' + '中文'.repeat(100) + '\n结论';
  for (const ext of ['txt', 'md', 'markdown']) {
    const path = '材料.' + ext;
    await writeFile(join(dir, path), text);
    const first = read(dir, path, { max_chars: 100 });
    const rest = read(dir, path, { offset: 100 });
    assert.equal(first.text + rest.text, text);
    assert.equal(first.total_chars, text.length);
    assert.ok(first.truncated);
    assert.equal(rest.truncated, false);
  }
});

test('an image placeholder in a mixed PPTX does not count as slide text', async t => {
  const dir = await fixture(t);
  const ppt = new (require('pptxgenjs'))();
  const { createCanvas } = require('@napi-rs/canvas');
  ppt.addSlide().addText('北区 180 件');
  ppt.addSlide().addImage({ data: createCanvas(32, 20).toDataURL('image/png'), x: 0, y: 0, w: 4, h: 3 });
  await ppt.writeFile({ fileName: join(dir, '报告.pptx') });
  const result = read(dir, '报告.pptx');
  assert.match(result.text, /北区 180 件/);
  assert.equal(result.requires_ocr, true);
  assert.deepEqual(result.pages_without_text, [2]);
});

test('PDF uses the bundled CJK character map and identifies pages without text', async t => {
  const dir = await fixture(t);
  const { PDFDocument, PDFString, PDFName } = require('pdf-lib');
  const doc = await PDFDocument.create();
  const ctx = doc.context;
  const descendant = ctx.register(ctx.obj({
    Type: 'Font', Subtype: 'CIDFontType0', BaseFont: 'Heiti',
    CIDSystemInfo: { Registry: PDFString.of('Adobe'), Ordering: PDFString.of('GB1'), Supplement: 5 },
  }));
  const font = ctx.register(ctx.obj({
    Type: 'Font', Subtype: 'Type0', BaseFont: 'Heiti', Encoding: 'UniGB-UTF16-H', DescendantFonts: [descendant],
  }));
  const page = doc.addPage();
  page.node.setFontDictionary(PDFName.of('F1'), font);
  // UTF-16BE character codes for 北区收入439元, with no embedded ToUnicode table.
  page.node.addContentStream(ctx.register(ctx.stream('BT /F1 12 Tf 60 700 Td <5317533a653651650034003300395143> Tj ET')));
  doc.addPage();
  await writeFile(join(dir, '中文.pdf'), await doc.save());
  const result = read(dir, '中文.pdf');
  assert.match(result.text, /北区收入439元/);
  assert.deepEqual(result.pages_without_text, [2]);
});
