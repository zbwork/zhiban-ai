import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { mkdtemp, mkdir, writeFile, readFile, realpath, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomUUID, createHash } from 'node:crypto';

const windows = process.platform === 'win32';
const packageRoot = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(packageRoot, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
for (const scenario of ['codex-native-full', 'codex-native-ask', 'codex-native-deny', 'codex-native-wrapped']) test('real Codex native workspace: ' + scenario, { timeout: windows ? 240000 : 120000 }, async () => {
  const wrapped = scenario === 'codex-native-wrapped';
  const mode = wrapped ? 'codex-native-full' : scenario;
  const model = wrapped ? 'gpt-6-astra' : 'test-model';
  // Exercise user-profile ancestry without reading or changing real config.
  const root = await realpath(await mkdtemp(join(tmpdir(), 'community-runtime-test-')));
  let calls = 0;
  const run = randomUUID(), employee = randomUUID();
  const stateRoot = join(root, 'community-runtime', employee);
  const customWorkspace = join(root, 'user-selected-workspace');
  await mkdir(customWorkspace);
  await mkdir(join(customWorkspace,'fixture-package'));
  await writeFile(join(customWorkspace,'fixture-package','package.json'),JSON.stringify({name:'native-install-probe',version:'1.0.0'}));
  const skillsDir = join(stateRoot, 'skills', randomUUID());
  await mkdir(join(skillsDir, 'community-verification', 'references'), { recursive: true });
  await writeFile(join(skillsDir, 'community-verification', 'SKILL.md'), '---\nname: community-verification\ndescription: COMMUNITY_SKILL_RESOURCE_CHECK\n---\nUse references/data.txt.');
  await writeFile(join(skillsDir, 'community-verification', 'references/data.txt'), 'full-package-resource');
  const attachmentRoot = join(root, 'community_attachments', employee);
  await mkdir(attachmentRoot, { recursive: true });
  const attachmentPath = join(attachmentRoot, 'input.txt');
  await writeFile(attachmentPath, 'original-attachment-bytes');
  const attachment = { name: 'input.txt', path: attachmentPath, size: 25, sha256: createHash('sha256').update('original-attachment-bytes').digest('hex') };
  let importedFile;
  const server = createServer(async (req, res) => {
    const chunks = []; for await (const chunk of req) chunks.push(chunk);
    const body = JSON.parse(Buffer.concat(chunks));
    assert.equal(req.headers.authorization, 'Bearer test-only-key');
    assert.equal(req.url, mode.startsWith('codex') ? '/v1/responses' : '/v1/chat/completions');
    assert.equal(body.model, model);
    if (!importedFile) {
      const serialized = JSON.stringify(body);
      assert.ok(!serialized.includes('OLD_SLIDE_BRIEF_FROM_HISTORY'), 'old user requests stay in the scoped history tool');
      // Codex gets a compact index (real schemas arrive through MCP); DSH keeps the full text backup.
      assert.ok(serialized.includes(mode.startsWith('codex') ? '补充能力：本地 MCP' : '本轮实际工具目录'));
      if (mode.startsWith('codex')) assert.equal(serialized.includes('本轮实际工具目录'), false);
      assert.equal(serialized.includes('search_files(scope=home)'), false);
      assert.equal(serialized.includes('computer_capabilities'), false);
      importedFile = serialized.match(/attachments-[^\/\\"]+\/1-input.txt/)?.[0];
      assert.ok(importedFile, 'model receives relative original attachment path');
    }
    const denied = mode === 'codex-native-deny';
    let command = process.platform === 'win32'
      ? `node -e "require('pptxgenjs');require('node:fs').writeFileSync('native.txt','native-ok');console.log(process.cwd())"`
      : `node -e "require('pptxgenjs');require('node:fs').writeFileSync('native.txt','native-ok');console.log(process.cwd())"`;
    if (mode === 'codex-native-full' && process.platform === 'darwin') command += ` && npm --version && npx --version && npm install --offline --no-audit --ignore-scripts ./fixture-package && python3 -m venv --without-pip .native-venv && node -e "const s=require('http').createServer((q,r)=>r.end('preview-ok'));s.listen(0,'127.0.0.1',async()=>{console.log(await (await fetch('http://127.0.0.1:'+s.address().port)).text());s.close()})"`;
    const steps = [ windows ? ['local_shell', {command, workspace_runtime:'bundled', timeout_ms:180000}] : ['exec_command', {cmd:command,login:false,yield_time_ms:10000,max_output_tokens:2000,...(mode !== 'codex-native-full' ? {sandbox_permissions:'require_escalated',justification:'Native workspace execution test'} : {})}],
      ...(!denied ? [['publish_artifact',{path:'native.txt',mime:'text/plain'}]] : []) ];
    const step = steps[calls++];
    if (mode.startsWith('codex')) {
      assert.notEqual(body.tool_choice, 'auto');
      const namespace = (body.tools ?? []).find(tool => tool.type === 'namespace' && tool.tools?.some(child => child.name === step?.[0]));
      const name = namespace ? step?.[0] : (body.tools ?? []).find(tool => tool.name?.endsWith(step?.[0]))?.name ?? 'mcp__local__' + step?.[0];
      const item = step ? { type: 'function_call', id: 'fc_' + calls, call_id: 'call-' + calls, name, ...(namespace ? { namespace: namespace.name } : {}), arguments: JSON.stringify(step[1]), status: 'completed' } : { type: 'message', id: 'msg_' + calls, role: 'assistant', status: 'completed', content: [{ type: 'output_text', text: '本机验证完成', annotations: [] }] };
      if (wrapped && step) {
        assert.ok(body.input.some(item => item.type === 'additional_tools' && item.tools?.some(ns =>
          ns.name === 'functions' && ns.tools?.some(t => t.name === 'exec' && t.type === 'custom'))));
        item.name = 'exec';
        delete item.namespace;
        const tool = step[0] === 'exec_command' ? 'exec_command' : 'mcp__local__' + step[0];
        item.arguments = JSON.stringify({input: 'text(await tools.' + tool + '(' + JSON.stringify(step[1]) + '));'});
      }
      const response = { id: 'resp_' + calls, object: 'response', status: 'completed', model, output: [item], usage: { input_tokens: 10, output_tokens: 10, total_tokens: 20 } };
      const events = [ ['response.created', { response: { ...response, status: 'in_progress', output: [] } }], ['response.output_item.added', { output_index: 0, item: step ? { ...item, arguments: '' } : item }],
        ...(step ? [['response.function_call_arguments.delta', { item_id: item.id, output_index: 0, delta: item.arguments }], ['response.function_call_arguments.done', { item_id: item.id, output_index: 0, arguments: item.arguments }]] : []),
        ['response.output_item.done', { output_index: 0, item }], ['response.completed', { response: mode === 'codex-missing-response-id' && calls === 1 ? Object.fromEntries(Object.entries(response).filter(([key]) => key !== 'id')) : response }] ];
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      res.end(events.map(([type, data], sequence_number) => 'event: ' + type + '\ndata: ' + JSON.stringify({ type, sequence_number, ...data }) + '\n\n').join(''));
      return;
    }

  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const child = spawn(process.execPath, [join(packageRoot, 'dist/desktop/community.js')], { env: { ...Object.fromEntries(['HOME', 'USERPROFILE', 'SystemRoot', 'WINDIR', 'TEMP', 'TMP', 'ProgramFiles', 'ProgramFiles(x86)', 'LOCALAPPDATA'].filter(key => process.env[key] !== undefined).map(key => [key, process.env[key]])), ...(process.platform === 'win32' ? { HOME: root, USERPROFILE: root, APPDATA: join(root, 'AppData/Roaming'), LOCALAPPDATA: join(root, 'AppData/Local') } : {}), LANG: 'en_US.UTF-8' }, stdio: ['pipe', 'pipe', 'pipe'] });
  const lines = createInterface({ input: child.stdout });
  const events = []; let workspace; let broker; let key; let approved = false;
  const send = value => child.stdin.write(JSON.stringify(value) + '\n');
  const done = new Promise((resolve, reject) => {
    child.once('exit', code => reject(new Error('helper exited ' + code)));
    child.stderr.resume();
    lines.on('line', async line => {
      try {
      const event = JSON.parse(line); events.push(event);
      if (event.type === 'ready') {
        broker = event.url; key = event.key;
        let confirmation;
        if (mode === 'codex-native-full') {
          const proof = await fetch(broker + '/app/workspaces/full-confirmation', { method: 'POST', headers: { authorization: 'Bearer ' + key, 'content-type': 'application/json' }, body: JSON.stringify({ conversation: employee }) });
          confirmation = (await proof.json()).id;
        }
        send({ type: 'submit', mode: mode.endsWith('ask') ? 'ask' : mode === 'codex-native-full' ? 'full' : 'assist', ...(confirmation ? { confirmation } : {}), id: run, employee, name: 'test', messageId: randomUUID(), workspace: customWorkspace, engine: mode.startsWith('codex') ? 'codex_app_server' : 'dsh', model, message: 'Write hello.txt, read it and run a shell command. This is an integration test.', persona: 'Use tools.', skillsDir, attachments: [attachment], history: JSON.stringify([{ role: 'user', content: 'OLD_SLIDE_BRIEF_FROM_HISTORY' }]), route: { baseURL: 'http://127.0.0.1:' + server.address().port, apiKey: 'test-only-key', headers: {}, protocol: 'openai-compatible' } });
      }
      if (event.type === 'accepted') workspace = event.workspace;
      if (event.type === 'approval') {
        approved = true;
        const path = mode === 'cancel' ? '/app/runs/' + run + '/cancel' : '/app/runs/' + run + '/approvals/' + event.id;
        fetch(broker + path, { method: 'POST', headers: { authorization: 'Bearer ' + key, 'content-type': 'application/json' }, body: JSON.stringify(mode === 'cancel' ? { fence: 1 } : { revision: event.revision, approved: mode !== 'codex-native-deny', scope: 'once' }) }).catch(reject);
      }
      if (event.type === 'error') { if (mode === 'full-unconfirmed') resolve(event); else reject(new Error(event.code)); }
      if (event.type === 'result') resolve(event);
      } catch (error) { reject(error); }
    });
  });
  try {
    send({ type: 'initialize', privateRoot: stateRoot, documentsRoot: join(root, 'documents') });
    const result = await Promise.race([done, new Promise((_, reject) => setTimeout(() => reject(new Error('runtime timeout: ' + JSON.stringify(events.slice(-5)))), (windows ? 220000 : 100000)).unref())]);
    assert.equal(result.frame.event,'message.completed',JSON.stringify(result));
    const native = events.filter(e=>e.frame?.data?.tool_name===(windows ? 'mcp__local__local_shell' : 'codex.commandExecution'));
    assert.ok(native.length > 0, 'command execution must be reported');
    if (mode === 'codex-native-deny') {
      await assert.rejects(readFile(join(customWorkspace,'native.txt')));
      assert.equal(result.files.length,0);
    } else {
      assert.equal(await readFile(join(customWorkspace,'native.txt'),'utf8'),'native-ok');
      assert.equal(result.files.length,1,JSON.stringify(events.slice(-8)));
      assert.ok(native.some(e=>String(e.frame.data.tool_result).replaceAll(/\\+/g,'/').includes(customWorkspace.replaceAll('\\','/'))), 'native cwd is the actual workspace');
    }
    assert.equal(approved,mode !== 'codex-native-full');
    if(mode === 'codex-native-full' && process.platform === 'darwin') assert.ok(native.some(e=>String(e.frame.data.tool_result).includes('preview-ok')),'native preview server can bind loopback');
  } finally {
    child.stdin.end();
    await Promise.race([new Promise(resolve => child.once('exit', resolve)), new Promise(resolve => setTimeout(() => { child.kill(); resolve(); }, 10000).unref())]);
    server.closeAllConnections(); server.close(); await rm(root, { recursive: true, force: true, maxRetries: 3 });
  }
});
