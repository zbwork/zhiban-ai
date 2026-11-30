import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { deckQualityIssues, contrast, runSourceText, pptxQualityFeedback } = await import(pathToFileURL(join(root, 'dist/desktop/deck-quality.js')));
const PptxGenJS = createRequire(join(root, 'package.json'))('pptxgenjs');

async function deck(build) {
  const pptx = new PptxGenJS(); pptx.layout = 'LAYOUT_WIDE';
  build(pptx);
  return new Uint8Array(await pptx.write({ outputType: 'nodebuffer' }));
}
const source = '第三季度销售额 1860 万元，同比增长 18%；订单量 9.2 万单；预算 120 万元。页数 12 页。';

test('flags invisible and faint text, small text and numbers absent from the source', async () => {
  const bytes = await deck(pptx => {
    const s = pptx.addSlide(); s.background = { color: '0D2035' };
    s.addText('销售额 1860 万元', { x: 0.5, y: 0.5, w: 8, h: 1, fontSize: 30, color: 'FFFFFF' });
    s.addText('9.2 万单', { x: 0.5, y: 2, w: 3, h: 0.6, fontSize: 22, color: '0D2035' });
    s.addText('订单量', { x: 0.5, y: 2.7, w: 3, h: 0.4, fontSize: 11, color: '1A2C44' });
    const t = pptx.addSlide();
    t.addShape(pptx.ShapeType.rect, { x: 1, y: 1, w: 6, h: 3, fill: { color: 'F28C28' } });
    t.addText('预算 120 万元，增长 540 万', { x: 1.5, y: 2, w: 5, h: 1, fontSize: 24, color: 'FFB070' });
    t.addText('第 3 页', { x: 11, y: 7, w: 1.5, h: 0.3, fontSize: 9, color: '666666' });
  });
  const issues = deckQualityIssues(bytes, { minPt: 14, source });
  const pick = (kind) => issues.filter(i => i.kind === kind).map(i => `${i.slide}:${i.text}`);
  assert.deepEqual(pick('low_contrast'), ['1:9.2 万单', '1:订单量', '2:预算 120 万元，增长 540 万']);
  assert.match(issues.find(i => i.text === '9.2 万单').detail, /几乎不可见/);
  assert.deepEqual(pick('small_text'), ['1:订单量', '2:第 3 页']);
  // 540 is not in the source; small ordinals such as page 3 are ignored.
  assert.deepEqual(pick('unsourced_number'), ['2:540']);
});

test('a readable deck with sourced numbers has no issues, and accents on light grounds are accepted', async () => {
  const bytes = await deck(pptx => {
    const s = pptx.addSlide(); s.background = { color: 'F7F8FA' };
    s.addText('销售额 1860 万元，同比增长 18%', { x: 0.5, y: 0.5, w: 10, h: 1, fontSize: 30, color: '0D2035' });
    s.addText('18%', { x: 0.5, y: 2, w: 3, h: 1.5, fontSize: 72, color: 'F28C28' });
    s.addText('订单量 9.2 万单', { x: 0.5, y: 4, w: 6, h: 0.6, fontSize: 18, color: '334155' });
  });
  assert.deepEqual(deckQualityIssues(bytes, { minPt: 14, source }), []);
  assert.ok(contrast('FFFFFF', '000000') > 20 && contrast('0D2035', '0D2035') === 1);
});

test('source text is the user turns only, and feedback is limited to PPTX', async () => {
  const run = { task: { message: '确认' }, config: { prompt: '确认，继续', history: JSON.stringify([{ role: 'user', content: '销售额 1860' }, { role: 'assistant', content: '我编了 999' }]) } };
  const text = runSourceText(run);
  assert.match(text, /1860/); assert.match(text, /确认，继续/); assert.doesNotMatch(text, /999/);
  const bytes = await deck(pptx => { pptx.addSlide().addText('销售额 999', { x: 1, y: 1, w: 5, h: 1, fontSize: 24, color: '111111' }); });
  assert.deepEqual(pptxQualityFeedback(run, 'a.docx', bytes), {});
  const feedback = pptxQualityFeedback(run, 'deck.pptx', bytes);
  assert.deepEqual(feedback.quality_counts, { unsourced_number: 1 });
  assert.match(feedback.quality_next_step, /误报/);
});

test('publish_artifact returns quality feedback without marking the publication as failed', async () => {
  const { ArtifactStore } = await import(pathToFileURL(join(root, 'dist/desktop/artifacts.js')));
  const { localTools } = await import(pathToFileURL(join(root, 'dist/desktop/tools.js')));
  const temp = await mkdtemp(join(tmpdir(), 'community-deck-quality-'));
  try {
    const workspace = join(temp, 'workspace'); await mkdir(workspace);
    await writeFile(join(workspace, 'deck.pptx'), await deck(pptx => { const s = pptx.addSlide(); s.background = { color: '0D2035' }; s.addText('1860', { x: 1, y: 1, w: 5, h: 1, fontSize: 40, color: '0D2035' }); }));
    const artifacts = new ArtifactStore(join(temp, 'private', 'artifacts'));
    const task = { tenant: 't', account: 'a', device: 'd', employee: 'e', conversation: 'c', run: 'r', message: '销售额 1860' };
    const run = { task, config: { workspace, history: '[]', prompt: '销售额 1860' }, artifacts: [], deliverables: undefined };
    const publish = localTools({ privateRoot: join(temp, 'private'), artifacts, brokerPort: 34567 }).find(t => t.name === 'publish_artifact');
    const result = await publish.call(run, { path: 'deck.pptx', mime: 'application/vnd.openxmlformats-officedocument.presentationml.presentation' }, new AbortController().signal);
    assert.deepEqual(result.quality_counts, { low_contrast: 1 });
    assert.equal(publish.isError(result), false);
    assert.equal(run.artifacts.length, 1);
  } finally { await rm(temp, { recursive: true, force: true }); }
});

test('word limit comes from the user request and ignores running headers and page numbers', async () => {
  const { slideWordLimit } = await import(pathToFileURL(join(root, 'dist/desktop/deck-quality.js')));
  assert.equal(slideWordLimit('文字全部用可编辑文本框，正文不小于 14pt，每页文字不超过 120 字。'), 120);
  assert.equal(slideWordLimit('每句话不超过 20 个字，每页正文不超过 60 字。'), 60);
  assert.equal(slideWordLimit('每列不超过 60 字'), undefined);
  assert.equal(slideWordLimit('旧任务每页文字不超过 60 字。\n新任务每页文字不超过 120 字。'), 120);
  assert.equal(slideWordLimit('每页文字不超过 120 字。\n改为每页文字不超过 80 字。'), 80);
  const header = '青禾家居｜运营经理';
  const bytes = await deck(pptx => {
    for (const [i, body] of [['一'.repeat(100)], ['二'.repeat(130)], ['三'.repeat(50)]].entries()) {
      const s = pptx.addSlide();
      s.addText(header, { x: 0.3, y: 0.1, w: 4, h: 0.4, fontSize: 14, color: '111111' });
      s.addText(body[0], { x: 0.5, y: 1, w: 12, h: 4, fontSize: 18, color: '111111' });
      s.addText(String(i + 1), { x: 12.5, y: 7, w: 0.5, h: 0.3, fontSize: 14, color: '111111' });
    }
  });
  const issues = deckQualityIssues(bytes, { source: '每页文字不超过 120 字' }).filter(i => i.kind === 'too_many_words');
  assert.deepEqual(issues.map(i => [i.slide, i.text]), [[2, '130 字']]);
  assert.deepEqual(deckQualityIssues(bytes, { source: '没有字数要求' }).filter(i => i.kind === 'too_many_words'), []);
});

test('short labels and values that cannot fit their text box are reported; explicit breaks are not wraps', async () => {
  const bytes = await deck(pptx => {
    const s = pptx.addSlide();
    s.addText('1860 万元', { x: 0.5, y: 0.5, w: 1.6, h: 0.8, fontSize: 32, bold: true, color: '111111' });
    s.addText('9.2 万单', { x: 0.5, y: 2, w: 3, h: 0.8, fontSize: 32, bold: true, color: '111111' });
    s.addText([{ text: '竞品加大补贴', options: { breakLine: true } }, { text: '素材更新慢' }], { x: 4, y: 2, w: 2.2, h: 1.2, fontSize: 18, color: '111111' });
    s.addText('销售额 1860 万元', { x: 4, y: 4, w: 1, h: 0.5, fontSize: 18, color: '111111', fit: 'none', wrap: false });
    s.addText('这是一段较长的正文说明，超过十四个字时允许自然换行，不算作数值折行问题。', { x: 7, y: 2, w: 3, h: 2, fontSize: 18, color: '111111' });
  });
  const wrapped = deckQualityIssues(bytes, {}).filter(i => i.kind === 'wrapped_text').map(i => i.text);
  assert.deepEqual(wrapped, ['1860 万元']);
});
