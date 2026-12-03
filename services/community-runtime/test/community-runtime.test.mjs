import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { mkdtemp, mkdir, writeFile, readFile, realpath, rm, symlink } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const packageRoot = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(packageRoot, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { communityModel } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/community.js')));
const { DesktopBroker } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/broker.js')));
const { readModelFailure } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/model-error.js')));
const { officeCreate, officeCreateInput } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/office-schema.js')));
const { z } = await import(pathToFileURL(join(packageRoot, 'node_modules/zod/index.js')));

test('broker normalizes only the default Responses tool choice before BYOK forwarding', async () => {
  const run = { task: { model: 'fixture', engine: 'codex' }, config: { protocol: 'openai-compatible' }, controller: new AbortController() };
  const seen = [];
  const broker = new DesktopBroker({
    supervisor: () => ({ authorize: () => run }), tools: [],
    model: async (_task, protocol, body) => {
      seen.push({ protocol, body });
      return new Response(JSON.stringify({ status: 'completed', output: [{ type: 'message', content: [{ type: 'output_text', text: 'OK' }] }] }), { headers: { 'content-type': 'application/json' } });
    },
  });
  const base = await broker.listen();
  try {
    for (const protocol of ['responses', 'chat/completions']) {
      for (const choice of [undefined, 'auto', 'none', 'required', { type: 'function', name: 'clock' }]) {
        const response = await fetch(base + '/llmgw/v1/by-key/' + protocol, {
          method: 'POST', headers: { authorization: 'Bearer scoped-key', 'content-type': 'application/json' },
          body: JSON.stringify({ model: 'fixture', tool_choice: choice }),
        });
        assert.equal(response.status, 200);
        await response.text();
        assert.equal(seen.at(-1).protocol, protocol);
        assert.deepEqual(seen.at(-1).body.tool_choice, protocol === 'responses' && choice === 'auto' ? undefined : choice);
      }
    }
  } finally { await broker.close(); }
});

test('publication prerequisite refuses before side effects, permits reads and resumes after explicit declaration', async () => {
  let executed = 0;
  const run = { task: { run: 'delivery-prerequisite' }, requireDeliveryDeclaration: true, controller: new AbortController(),
    policy: { execute: async (_request, call, signal) => { executed++; return call(signal); } } };
  const tools = [
    { name: 'publish_artifact', description: '', operation: 'write', schema: z.object({path:z.string(),text:z.string()}).strict(), inputSchema: {}, call: async () => ({ok:true}) },
    { name: 'read_file', description: '', operation: 'read', schema: z.object({path:z.string()}).strict(), inputSchema: {}, call: async () => ({text:'read-only'}) },
    { name: 'declare_deliverables', description: '', operation: 'read', schema: z.object({files:z.array(z.object({name:z.string()}))}), inputSchema: {}, call: async (_run,args) => { run.deliverables=args.files; return {ok:true}; } },
  ];
  const broker = new DesktopBroker({supervisor:()=>({authorize:()=>run}),tools,model:async()=>{throw new Error('unexpected model call');}});
  const base=await broker.listen();
  const call=async(name,args)=>(await fetch(base+'/worker/tools/call',{method:'POST',headers:{authorization:'Bearer fixture','content-type':'application/json'},body:JSON.stringify({name,arguments:args})})).json();
  try {
    const refused=await call('publish_artifact',{path:'result.txt',text:'verified'});
    assert.equal(refused.isError,true);assert.match(refused.content[0].text,/local.delivery_declaration_required/);assert.equal(executed,0);
    assert.equal((await call('read_file',{path:'input.txt'})).isError,false);assert.equal(executed,1);
    await call('declare_deliverables',{files:[{name:'result.txt'}]});
    assert.equal((await call('publish_artifact',{path:'result.txt',text:'verified'})).isError,false);assert.equal(executed,3);
    run.deliverables=undefined;run.requireDeliveryDeclaration=false;
    assert.equal((await call('publish_artifact',{path:'legacy.txt',text:'legacy'})).isError,false);assert.equal(executed,4);
  } finally {await broker.close();}
});

test('Responses final ID is inherited only from an unambiguous identity on this stream', async () => {
  const { normalizeResponsesTools } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/responses-tools.js')));
  const stream = events => new Response(events.map(e => 'data: ' + JSON.stringify(e) + '\n\n').join(''), {headers:{'content-type':'text/event-stream'}});
  const final = {type:'response.completed',response:{status:'completed',output:[]}};
  const created = id => ({type:'response.created',response:{id,status:'in_progress',output:[]}});
  const read = async events => (await normalizeResponsesTools(stream(events), undefined).text()).split('\n').filter(x=>x.startsWith('data:')).map(x=>JSON.parse(x.slice(5)));
  assert.equal((await read([created('resp_a'), final])).at(-1).response.id, 'resp_a');
  assert.equal((await read([final])).at(-1).response.id, undefined);
  assert.equal((await read([created('resp_a'),created('resp_b'),final])).at(-1).response.id, undefined);
  assert.equal((await read([created('resp_a'), {...final,response:{...final.response,id:'resp_existing'}}])).at(-1).response.id, 'resp_existing');
  assert.equal((await read([created('resp_a'), {...final,response:{...final.response,id:null}}])).at(-1).response.id, null);
});

test('skill reference paths remain scoped with native separators and junctions', async () => {
  const { localTools } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/tools.js')));
  const root = await mkdtemp(join(tmpdir(), 'community-skill-path-'));
  const skills = join(root, 'skills');
  const skill = join(skills, 'test-skill');
  const outside = join(root, 'outside');
  await mkdir(join(skill, 'references'), { recursive: true }); await mkdir(outside);
  await writeFile(join(skill, 'references/data.txt'), 'scoped-reference');
  await writeFile(join(outside, 'secret.txt'), 'must-not-read');
  await symlink(outside, join(skill, 'outside'), process.platform === 'win32' ? 'junction' : 'dir');
  try {
    const tool = localTools({ privateRoot: root, artifacts: {}, brokerPort: 34567 }).find(tool => tool.name === 'read_skill_file');
    const run = { config: { skillsDir: skills } };
    const invoke = path => tool.call(run, { skill_code: 'test-skill', path }, new AbortController().signal);
    assert.equal((await invoke('references/data.txt')).text, 'scoped-reference');
    for (const path of ['../outside/secret.txt', 'references\\data.txt', join(outside, 'secret.txt'), 'outside/secret.txt']) {
      await assert.rejects(invoke(path), { code: 'local.invalid_path' });
    }
  } finally { await rm(root, { recursive: true, force: true }); }
});

test('bundled skills are readable without turn bindings and cannot escape their root', async () => {
  const { localTools } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/tools.js')));
  const root = await mkdtemp(join(tmpdir(), 'community-builtin-skill-'));
  const bundled = join(root, 'bundled');
  await mkdir(join(bundled, 'office-local'), { recursive: true });
  await mkdir(join(bundled, 'visual-materials'));
  await mkdir(join(bundled, 'unlisted'));
  await writeFile(join(bundled, 'office-local', 'SKILL.md'), 'office instructions');
  await writeFile(join(bundled, 'visual-materials', 'SKILL.md'), 'visual instructions');
  await writeFile(join(bundled, 'unlisted', 'SKILL.md'), 'not available');
  await writeFile(join(root, 'outside.txt'), 'must-not-read');
  await symlink(join(root, 'outside.txt'), join(bundled, 'office-local', 'escape.txt'));
  try {
    const tool = localTools({ privateRoot: root, artifacts: {}, brokerPort: 34567, bundledSkillsRoot: bundled }).find(tool => tool.name === 'read_skill_file');
    const invoke = (skill_code, path = 'SKILL.md') => tool.call({ config: {} }, { skill_code, path }, new AbortController().signal);
    assert.equal((await invoke('office-local')).text, 'office instructions');
    assert.equal((await invoke('visual-materials')).text, 'visual instructions');
    await assert.rejects(invoke('unlisted'), { code: 'local.skill_unavailable' });
    await assert.rejects(invoke('office-local', '../unlisted/SKILL.md'), { code: 'local.invalid_path' });
    await assert.rejects(invoke('office-local', 'escape.txt'), { code: 'local.invalid_path' });
  } finally { await rm(root, { recursive: true, force: true }); }
});

test('office sheet schema uses portable bracket escaping and keeps host validation', () => {
  const schema = z.toJSONSchema(officeCreateInput);
  const pattern = schema.properties.sheets.items.properties.name.pattern;
  assert.ok(pattern.includes('\\['));
  const valid = { kind: 'xlsx', path: 'report.xlsx', sheets: [{ name: '收入 2026', headers: ['value'], rows: [['text', 1, true, null]] }] };
  assert.equal(officeCreate.safeParse(valid).success, true);
  for (const char of ['[', ']', ':', '*', '?', '/', '\\']) {
    const input = structuredClone(valid); input.sheets[0].name += char;
    assert.equal(officeCreate.safeParse(input).success, false, char);
    assert.equal(new RegExp(pattern).test(input.sheets[0].name), false, char);
  }
});

test('direct provider errors preserve HTTP categories without leaking raw error fields', async () => {
  let status = 400, message = 'WorkBuddy AI: invalid function call parameters SECRET';
  let errorCode = '';
  const server = createServer((_req, res) => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify({ error: { message, code: errorCode } })); });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  try {
    for (const [http, detail, providerCode, code] of [
      [400, message, '', 'model.tools_invalid'],
      [401, 'SECRET bad key', '', 'model.authentication_failed'],
      [429, 'SECRET too many', '', 'model.rate_limited'],
      [429, 'SECRET', 'insufficient_quota', 'model.upstream_quota'],
      [500, 'SECRET stack trace', '', 'model.upstream_failure'],
    ]) {
      status = http; message = detail; errorCode = providerCode;
      const response = await communityModel({ baseURL: 'http://127.0.0.1:' + server.address().port, apiKey: 'test-key', headers: {}, protocol: 'openai-compatible' }, { model: 'test' }, 'chat/completions', { model: 'test' }, AbortSignal.timeout(5000));
      const failure = await readModelFailure(response, AbortSignal.timeout(5000));
      assert.equal(failure.code, code);
      assert.ok(failure.message.includes('HTTP ' + http));
      assert.equal(JSON.stringify(failure).includes('SECRET'), false);
    }
  } finally { server.closeAllConnections(); server.close(); }
});

test('observed gateway rejection retries identical bytes once, without replaying tools', async () => {
  const original = globalThis.fetch;
  const route = { baseURL: 'https://api.beeaicloud.com/v1', apiKey: 'test-only', headers: {}, protocol: 'openai-compatible' };
  const body = { model: 'test', messages: [{ role: 'tool', tool_call_id: 'done', content: 'already executed' }] };
  const rejected = (message = 'Request body format invalid', code = 'bad_response_status_code') => new Response(JSON.stringify({ error: { code, message } }), { status: 400 });
  try {
    for (const message of ['Request body format invalid', 'WorkBuddy AI: invalid function call parameters']) {
      const sent = [];
      const diagnostics = [];
      globalThis.fetch = async (_url, init) => { sent.push(init.body); return sent.length === 1 ? rejected(message) : new Response('success'); };
      const response = await communityModel(route, { model: 'test' }, 'chat/completions', body, AbortSignal.timeout(5000), async event => { diagnostics.push(event); });
      assert.equal(await response.text(), 'success');
      assert.deepEqual(sent, [JSON.stringify(body), JSON.stringify(body)]);
      assert.deepEqual(diagnostics.map(d => [d.attempt, d.status]), [[1, 400], [2, 200]]);
      assert.equal(diagnostics[0].request, diagnostics[1].request);
      assert.equal(JSON.stringify(diagnostics).includes('already executed'), false);
      assert.equal(JSON.stringify(diagnostics).includes('test-only'), false);
    }
    let calls = 0;
    globalThis.fetch = async () => { calls++; return rejected(); };
    const response = await communityModel(route, { model: 'test' }, 'chat/completions', body, AbortSignal.timeout(5000));
    assert.equal(response.status, 400); assert.equal(calls, 2);
    for (const [destination, message, code] of [
      ['https://api.beeaicloud.com/v1', 'invalid tools schema', 'invalid_request_error'],
      ['https://example.com/v1', 'Request body format invalid', 'bad_response_status_code'],
    ]) {
      calls = 0; globalThis.fetch = async () => { calls++; return rejected(message, code); };
      await communityModel({ ...route, baseURL: destination }, { model: 'test' }, 'chat/completions', body, AbortSignal.timeout(5000));
      assert.equal(calls, 1);
    }
    calls = 0; const controller = new AbortController();
    globalThis.fetch = async () => { calls++; controller.abort(); return rejected(); };
    await assert.rejects(communityModel(route, { model: 'test' }, 'chat/completions', body, controller.signal));
    assert.equal(calls, 1);
    calls = 0; globalThis.fetch = async () => { calls++; return new Response('stream'); };
    const success = await communityModel(route, { model: 'test' }, 'chat/completions', body, AbortSignal.timeout(5000));
    assert.equal(await success.text(), 'stream'); assert.equal(calls, 1);
  } finally { globalThis.fetch = original; }
});

test('model proxy rejects redirects, nonlocal HTTP, model mismatch and protocol mismatch', async () => {
  const task = { model: 'test-model' };
  const signal = AbortSignal.timeout(5000);
  const route = { baseURL: 'http://example.com', apiKey: 'test-only-key', headers: {}, protocol: 'openai-compatible' };
  await assert.rejects(communityModel(route, task, 'chat/completions', { model: task.model }, signal));
  route.baseURL = 'https://example.com';
  await assert.rejects(communityModel(route, task, 'chat/completions', { model: 'other' }, signal));
  await assert.rejects(communityModel(route, task, 'messages', { model: task.model }, signal));
  let leaked = false;
  const server = createServer((req, res) => {
    if (req.url === '/leak') { leaked = true; res.end('{}'); }
    else { res.writeHead(302, { location: '/leak' }); res.end(); }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  try {
    route.baseURL = 'http://127.0.0.1:' + server.address().port;
    await assert.rejects(communityModel(route, task, 'chat/completions', { model: task.model }, signal));
    assert.equal(leaked, false);
  } finally { server.closeAllConnections(); server.close(); }
});

test('full access still requires one-time upload approval', async () => {
  const { LocalPolicy } = await import(pathToFileURL(join(packageRoot, 'dist/desktop/policy.js')));
  let pending;
  const policy = new LocalPolicy(randomUUID(), request => { pending = request; });
  const confirmation = policy.requestFull(); policy.setMode('full', confirmation.id);
  let executed = false;
  const result = policy.execute({ tool: 'upload_file', operation: 'upload', args: { artifact: 'immutable-id' } }, async () => { executed = true; });
  assert.ok(pending);
  assert.equal(executed, false);
  policy.approve(pending.id, pending.revision, false, 'once');
  await assert.rejects(result, error => error.code === 'local.approval_denied');
  assert.equal(executed, false);
});
