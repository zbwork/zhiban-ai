import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
const root = resolve(process.env.COMMUNITY_RUNTIME_TEST_ROOT ?? '.');
const { runOwnedCommand, CommandTimeoutError } = await import(pathToFileURL(join(root, 'dist/desktop/process.js')));
const { localTools } = await import(pathToFileURL(join(root, 'dist/desktop/tools.js')));

test('timeout retains completed phase output after process cleanup; cancellation stays distinct', { skip: process.platform === 'win32' }, async () => {
  const dir = await mkdtemp(join(tmpdir(), 'readyagent-timeout-'));
  const command = [process.execPath, '-e', 'console.log("phase-one-complete"); console.error("phase-two-started"); setInterval(()=>{},1000)'];
  try {
    await assert.rejects(runOwnedCommand(command, { cwd: dir, env: {}, signal: new AbortController().signal, timeoutMs: 400 }), e => {
      assert.ok(e instanceof CommandTimeoutError);
      assert.equal(e.code, 'local.command_timeout');
      assert.equal(e.output.code, 124);
      assert.match(e.output.stdout, /phase-one-complete/);
      assert.match(e.output.stderr, /phase-two-started/);
      assert.equal(e.timeoutMs, 400);
      return true;
    });
    await assert.rejects(runOwnedCommand(command, { cwd: dir, env: {}, signal: AbortSignal.timeout(400), timeoutMs: 10000 }), { code: 'local.command_cancelled' });
  } finally { await rm(dir, { recursive: true, force: true }); }
});

test('local_shell reports timeout as an error with partial output, not an approval rejection', { skip: process.platform !== 'darwin' }, async () => {
  const dir = await mkdtemp(join(tmpdir(), 'readyagent-shell-timeout-'));
  try {
    const tool = localTools({ privateRoot: join(dir, 'private'), artifacts: {}, brokerPort: 34567 }).find(t => t.name === 'local_shell');
    const result = await tool.call({ config: { workspace: dir }, policy: { mode: 'assist' } }, { command: 'printf phase-one-complete; sleep 30', timeout_ms: 400 }, new AbortController().signal);
    assert.equal(tool.isError(result), true);
    assert.equal(result.error, 'local.command_timeout');
    assert.equal(result.stdout, 'phase-one-complete');
    assert.equal(result.timeout_ms, 400);
  } finally { await rm(dir, { recursive: true, force: true }); }
});
