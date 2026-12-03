import assert from 'node:assert/strict';
import { mkdtemp, mkdir, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { pathToFileURL } from 'node:url';

test('a workspace-only Windows shell writes a deliverable before any optional component is installed',
  { skip: process.platform !== 'win32' }, async () => {
    const temp = await mkdtemp(join(tmpdir(), 'readyagent-skill-workspace-'));
    const previous = process.env.LOCALAPPDATA;
    try {
      process.env.LOCALAPPDATA = join(temp, 'appdata');
      const workspace = join(temp, 'workspace');
      const privateRoot = join(temp, 'private');
      await mkdir(workspace);
      await mkdir(privateRoot);
      const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
      const { localTools } = await import(pathToFileURL(join(root, 'dist/desktop/tools.js')));
      const shell = localTools({ privateRoot, brokerPort: 34567, artifacts: {} }).find(t => t.name === 'local_shell');
      const result = await shell.call({ config: { workspace }, policy: { mode: 'full' } }, {
        workspace_runtime: 'system', command: "Set-Content -LiteralPath 'deck.html' -Value '<html>test</html>' -Encoding ASCII",
      }, new AbortController().signal);
      assert.equal(result.code, 0, result.stderr);
      assert.equal((await readFile(join(workspace, 'deck.html'), 'ascii')).trim(), '<html>test</html>');
    } finally {
      if (previous === undefined) delete process.env.LOCALAPPDATA;
      else process.env.LOCALAPPDATA = previous;
      await rm(temp, { recursive: true, force: true });
    }
  });
