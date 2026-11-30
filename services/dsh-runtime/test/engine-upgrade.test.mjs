import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { createServer } from 'node:http';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root);
const load = file => import(pathToFileURL(join(root, file)));
const require = createRequire(join(root, 'package.json'));
const { TurnTranslator } = await load('dist/translate/translator.js');

for (const legacy of [false, true]) test(`tool results complete the turn and retain errors (${legacy ? 'Codex bridge' : 'DSH 0.2'})`, () => {
  const translator = new TurnTranslator('message', { strictTerminal: true });
  translator.push({ type: 'turn/start', data: { turn: 1 } });
  translator.push({ type: 'tool/call', data: { callId: 'call-1', name: 'read_file', arguments: '{}' } });
  const content = [{ type: 'text', text: 'missing file' }];
  const message = legacy
    ? { role: 'user', content: [{ type: 'tool-result', toolCallId: 'call-1', isError: true, content }] }
    : { role: 'tool', toolCallId: 'call-1', isError: true, content };
  const frames = translator.push({ type: 'tool/result', data: { message } });
  assert.equal(frames[0].data.tool_status, 'failed');
  assert.equal(frames[0].data.tool_result, 'missing file');
  assert.equal(translator.stats().toolErrors, 1);
  assert.equal(translator.push({ type: 'turn/end', data: { reason: { kind: 'completed' } } }).at(-1).event, 'message.completed');
});

test('DSH image batches validate first, persist via the host broker and replay normalized bytes', async () => {
  const { Context } = await import(pathToFileURL(require.resolve('@deepseek-ai/cordis')));
  const { DesktopEngine } = await load('dist/desktop/engine.js');
  const { default: Store } = await load('assets/bridge/local-attachments.mjs');
  const temp = await mkdtemp(join(tmpdir(), 'zhiban-dsh-image-upgrade-'));
  const ctx = new Context();
  const oldUrl = process.env.LOCAL_AGENT_BROKER_URL, oldKey = process.env.LOCAL_AGENT_BROKER_KEY;
  const task = { tenant: 't', account: 'a', device: 'd', loginSession: 's', conversation: 'c' };
  let count = 0, engine;
  const server = createServer(async (req, res) => {
    try {
      assert.equal(req.url, '/worker/attachments/image');
      assert.equal(req.headers.authorization, 'Bearer image-test-key');
      const chunks = []; for await (const chunk of req) chunks.push(chunk);
      const input = JSON.parse(Buffer.concat(chunks)); count++;
      const ref = await engine.saveImageAttachment(task, { ...input, data: Buffer.from(input.data, 'base64') }, new AbortController().signal);
      res.setHeader('content-type', 'application/json'); res.end(JSON.stringify(ref));
    } catch (error) { res.statusCode = 500; res.end(String(error)); }
  });
  try {
    await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
    process.env.LOCAL_AGENT_BROKER_URL = `http://127.0.0.1:${server.address().port}`;
    process.env.LOCAL_AGENT_BROKER_KEY = 'image-test-key';
    engine = new DesktopEngine({ packageRoot: root, cacheRoot: temp, brokerURL: process.env.LOCAL_AGENT_BROKER_URL });
    const { fingerprint } = await load('dist/desktop/ledger.js');
    const home = join(temp, fingerprint({ tenant:'t', account:'a', device:'d', session:'s', conversation:'c' }), 'home');
    await ctx.plugin(Store, { dshHome: home });
    const input = { mediaType: 'image/png', data: await require('sharp')({ create: { width: 1, height: 1, channels: 4, background: '#ffffff' } }).png().toBuffer() };
    await assert.rejects(ctx.attachments.saveImages([input, { ...input, data: Buffer.from('invalid') }]));
    assert.equal(count, 0);
    const [ref] = await ctx.attachments.saveImages([input]);
    assert.equal(count, 1);
    assert.equal(ref.width, 1); assert.equal(ref.height, 1);
    assert.ok((await ctx.attachments.readImage(ref)).data.byteLength > 0);
  } finally {
    await engine?.stop(); await ctx.fiber.dispose(); server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
    for (const [key, value] of [['LOCAL_AGENT_BROKER_URL', oldUrl], ['LOCAL_AGENT_BROKER_KEY', oldKey]]) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
    await rm(temp, { recursive: true, force: true });
  }
});
