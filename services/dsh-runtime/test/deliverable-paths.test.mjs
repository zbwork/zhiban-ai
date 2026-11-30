import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { ArtifactStore } = await import(pathToFileURL(join(root, 'dist/desktop/artifacts.js')));
const { deliveryDeclaration, declareDeliverables, existingDeliveryIssues, verifyLocalDeliverables } = await import(pathToFileURL(join(root, 'dist/desktop/deliverables.js')));

const task = { tenant: 't', account: 'a', device: 'd', employee: 'e', conversation: 'c', run: 'r' };
const owner = { ...task };

test('same file names in different folders can be declared and verified by relative path', async () => {
  const temp = await mkdtemp(join(tmpdir(), 'community-deliverable-paths-'));
  try {
    const workspace = join(temp, 'workspace');
    const store = new ArtifactStore(join(temp, 'private'));
    const run = { task, artifacts: [], deliverables: undefined };
    const files = deliveryDeclaration.parse({ files: [
      { name: 'demos/dir-1/index.html', mime: 'text/html', text_contains: ['方向 A'] },
      { name: 'demos/dir-2/index.html', mime: 'text/html', text_contains: ['方向 B'] },
      { name: 'brief.md', mime: 'text/markdown' },
    ] }).files;
    declareDeliverables(run, files);
    for (const [path, body] of [['demos/dir-1/index.html', '<p>方向 A</p>'], ['demos/dir-2/index.html', '<p>方向 A</p>'], ['brief.md', '# brief']]) {
      await mkdir(join(workspace, path, '..'), { recursive: true });
      await writeFile(join(workspace, path), body);
      run.artifacts.push(await store.publish(owner, workspace, path, path.endsWith('.md') ? 'text/markdown' : 'text/html'));
    }
    // dir-2 has the wrong content: only its own path is reported, not dir-1 that shares the basename.
    assert.deepEqual((await existingDeliveryIssues(run, store, { name: 'index.html', path: 'demos/dir-2/index.html' })).map(i => [i.name, i.missing_text]), [['demos/dir-2/index.html', ['方向 B']]]);
    assert.deepEqual(await existingDeliveryIssues(run, store, { name: 'index.html', path: 'demos/dir-1/index.html' }), []);
    await assert.rejects(verifyLocalDeliverables(run, store), /local.deliverable_content_mismatch/);

    await writeFile(join(workspace, 'demos/dir-2/index.html'), '<p>方向 B</p>');
    run.artifacts.push(await store.publish(owner, workspace, 'demos/dir-2/index.html', 'text/html'));
    await verifyLocalDeliverables(run, store);
  } finally { await rm(temp, { recursive: true, force: true }); }
});

test('declared paths stay inside the workspace and missing path files are reported as missing', async () => {
  for (const name of ['/abs.html', '../up.html', 'a/../b.html', 'a\\b.html', 'c:x.html', 'a//b.html']) {
    assert.throws(() => deliveryDeclaration.parse({ files: [{ name, mime: 'text/html' }] }), undefined, name);
  }
  const temp = await mkdtemp(join(tmpdir(), 'community-deliverable-paths-'));
  try {
    const workspace = join(temp, 'workspace');
    await mkdir(join(workspace, 'x'), { recursive: true });
    await writeFile(join(workspace, 'x/index.html'), '<p>x</p>');
    const store = new ArtifactStore(join(temp, 'private'));
    const run = { task, artifacts: [await store.publish(owner, workspace, 'x/index.html', 'text/html')], deliverables: undefined };
    declareDeliverables(run, deliveryDeclaration.parse({ files: [{ name: 'y/index.html', mime: 'text/html' }] }).files);
    // A same-name file elsewhere does not satisfy a path declaration.
    await assert.rejects(verifyLocalDeliverables(run, store), /local.deliverable_missing/);
  } finally { await rm(temp, { recursive: true, force: true }); }
});

test('HTML deliverables match visible text across markup and whitespace; writes report gaps immediately', async () => {
  const { visibleHtmlText, missingText, writtenDeliveryIssues } = await import(pathToFileURL(join(root, 'dist/desktop/deliverables.js')));
  const html = '<style>.x{content:"第四季度计划"}</style><h1><b>1860</b><span> 万元</span></h1><p>天猫&nbsp;52%</p><script>"抖音投产比"</script>';
  const visible = visibleHtmlText(html);
  assert.deepEqual(missingText(visible, ['1860 万元', '天猫 52%', '第四季度计划', '抖音投产比']), ['第四季度计划', '抖音投产比']);
  const run = { task, artifacts: [], deliverables: undefined };
  declareDeliverables(run, deliveryDeclaration.parse({ files: [{ name: 'demos/a/index.html', mime: 'text/html', text_contains: ['1860 万元', '第三季度'] }] }).files);
  assert.deepEqual(writtenDeliveryIssues(run, 'demos/a/index.html', html), [{ name: 'demos/a/index.html', missing_text: ['第三季度'] }]);
  assert.deepEqual(writtenDeliveryIssues(run, 'demos/b/index.html', html), []);
  assert.deepEqual(writtenDeliveryIssues(run, 'demos/a/index.html', '<p>第三季度 1860万元</p>'), []);

  // The final gate uses the same visible-text rule for published HTML.
  const temp = await mkdtemp(join(tmpdir(), 'community-deliverable-html-'));
  try {
    const workspace = join(temp, 'workspace');
    await mkdir(join(workspace, 'demos/a'), { recursive: true });
    await writeFile(join(workspace, 'demos/a/index.html'), '<h1>第三季度</h1><b>1860</b> <i>万元</i>');
    const store = new ArtifactStore(join(temp, 'private'));
    run.artifacts.push(await store.publish(owner, workspace, 'demos/a/index.html', 'text/html'));
    await verifyLocalDeliverables(run, store);
  } finally { await rm(temp, { recursive: true, force: true }); }
});
