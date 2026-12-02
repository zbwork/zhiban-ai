import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { ArtifactStore } = await import(pathToFileURL(join(root, 'dist/desktop/artifacts.js')));
const { exportCommunityArtifacts } = await import(pathToFileURL(join(root, 'dist/desktop/community-artifacts.js')));

test('same-name revisions and files from different folders export without collisions', async () => {
  const temp = await mkdtemp(join(tmpdir(), 'community-export-'));
  try {
    const workspace = join(temp, 'workspace');
    await mkdir(join(workspace, 'other'), { recursive: true });
    const store = new ArtifactStore(join(temp, 'private', 'artifacts'));
    const owner = { tenant: 't', account: 'a', device: 'd', employee: 'e', conversation: 'c', run: 'r' };
    const versions = [];
    for (const [name, content] of [['deck.pptx', 'v1'], ['deck.pptx', 'v2'], ['other/deck.pptx', 'other']]) {
      await writeFile(join(workspace, name), content);
      versions.push(await store.publish(owner, workspace, name, 'application/octet-stream'));
    }
    const files = await exportCommunityArtifacts(store, owner, join(temp, 'outputs'), versions);
    assert.deepEqual(await Promise.all(files.map(file => readFile(file.path, 'utf8'))), ['v1', 'v2', 'other']);
    assert.equal(new Set(files.map(file => file.path)).size, 3);
    assert.deepEqual(files.map(file => basename(file.path)), ['deck.pptx', 'deck.pptx', 'deck.pptx']);
    assert.deepEqual(files.map(file => file.local_artifact), versions.map(file => file.local_artifact));
    await assert.rejects(exportCommunityArtifacts(store, { ...owner, conversation: 'different' }, join(temp, 'denied'), versions), /local.artifact_owner_mismatch/);
  } finally { await rm(temp, { recursive: true, force: true }); }
});
