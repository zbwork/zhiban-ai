import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { createServer } from 'node:http';

const packageRoot = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(packageRoot, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');

// Fake app-server: records every request, lists one skill inside FAKE_SKILLS_DIR and one outside it.
const fakeServer = `
  const fs = require('node:fs');
  const send = (m) => process.stdout.write(JSON.stringify(m) + '\\n');
  fs.writeFileSync('argv.json', JSON.stringify(process.argv.slice(2)));
  require('node:readline').createInterface({ input: process.stdin }).on('line', (line) => {
    const m = JSON.parse(line);
    if (m.id === undefined) return;
    fs.appendFileSync('requests.jsonl', JSON.stringify({ method: m.method, params: m.params }) + '\\n');
    if (m.method === 'skills/list') send({ id: m.id, result: { data: [{ cwd: m.params.cwds[0], errors: [], skills: [
      { name: 'huashu-design', description: 'd', path: process.env.FAKE_SKILLS_DIR + '/huashu-design/SKILL.md', scope: 'user', enabled: true },
      { name: 'office-local', description: 'd', path: '/elsewhere/office-local/SKILL.md', scope: 'user', enabled: true },
    ] }] } });
    else if (m.method === 'thread/start' || m.method === 'thread/resume') send({ id: m.id, result: { thread: { id: 't1' } } });
    else if (m.method === 'turn/start') {
      send({ id: m.id, result: { turn: { id: 'u1' } } });
      send({ method: 'turn/completed', params: { threadId: 't1', turnId: 'u1', turn: { status: 'completed' } } });
    } else send({ id: m.id, result: {} });
  });
`;

async function runBridge(root, turn, brokerURL = 'http://127.0.0.1:9/') {
  const child = spawn(process.execPath, [join(packageRoot, 'assets/bridge/codex-app-server.mjs')], {
    cwd: root, env: { ...process.env, LOCAL_AGENT_BROKER_URL: brokerURL, LOCAL_AGENT_BROKER_KEY: 'k', FAKE_SKILLS_DIR: join(root, 'skills') },
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  let out = '';
  child.stdout.on('data', (chunk) => { out += chunk; });
  child.stdin.end(JSON.stringify({ binary: process.execPath, cwd: root, messageId: 'm1', model: 'gpt-6-astra', effort: 'high', instructions: '你是小知', prompt: '做一份 PPT', ...turn }));
  await once(child, 'exit');
  const requests = (await readFile(join(root, 'requests.jsonl'), 'utf8')).trim().split('\n').map((line) => JSON.parse(line));
  await rm(join(root, 'requests.jsonl'));
  return { out, requests };
}

test('bridge keeps Codex base instructions and sends the persona as developer instructions', { skip: process.platform === 'win32', timeout: 15000 }, async () => {
  const root = await mkdtemp(join(tmpdir(), 'community-codex-bridge-'));
  try {
    await writeFile(join(root, 'app-server'), fakeServer);
    const { out, requests } = await runBridge(root, {});
    const start = requests.find((r) => r.method === 'thread/start');
    assert.equal(start.params.developerInstructions, '你是小知');
    assert.equal('baseInstructions' in start.params, false);
    // Without selected skills, no extra root is registered and the input is plain text.
    assert.equal(requests.some((r) => r.method === 'skills/extraRoots/set'), false);
    assert.deepEqual(requests.find((r) => r.method === 'turn/start').params.input, [{ type: 'text', text: '做一份 PPT' }]);
    assert.match(out, /"event":"message\.completed"/);
    // Same model-request retry policy as the desktop client (Codex defaults).
    const argv = JSON.parse(await readFile(join(root, 'argv.json'), 'utf8'));
    assert.ok(argv.includes('model_providers.zhiban.request_max_retries=4'));
    assert.ok(argv.includes('model_providers.zhiban.stream_max_retries=5'));
  } finally { await rm(root, { recursive: true, force: true }); }
});

test('bridge selects skills from the run snapshot natively, once per resumed thread', { skip: process.platform === 'win32', timeout: 15000 }, async () => {
  const root = await mkdtemp(join(tmpdir(), 'community-codex-bridge-'));
  try {
    await writeFile(join(root, 'app-server'), fakeServer);
    const skillsDir = join(root, 'skills');
    const statePath = join(root, 'thread.json');
    const first = await runBridge(root, { skillsDir, statePath });
    assert.deepEqual(first.requests.find((r) => r.method === 'skills/extraRoots/set').params, { extraRoots: [skillsDir] });
    assert.equal(first.requests.find((r) => r.method === 'skills/list').params.forceReload, true);
    // Only skills discovered under this run's snapshot are selected; built-ins are not forced in.
    assert.deepEqual(first.requests.find((r) => r.method === 'turn/start').params.input, [
      { type: 'skill', name: 'huashu-design', path: join(skillsDir, 'huashu-design/SKILL.md') },
      { type: 'text', text: '做一份 PPT' },
    ]);

    // A confirmation turn resumes the same thread; the skill instructions are already in its history.
    const second = await runBridge(root, { skillsDir, statePath, prompt: '确认' });
    assert.ok(second.requests.some((r) => r.method === 'thread/resume'));
    assert.deepEqual(second.requests.find((r) => r.method === 'turn/start').params.input, [{ type: 'text', text: '确认' }]);
    assert.match(second.out, /"event":"message\.completed"/);
  } finally { await rm(root, { recursive: true, force: true }); }
});

for (const scenario of ['final-only','checkpoint','continue-generation']) test('bridge native ' + scenario, { skip: process.platform === 'win32', timeout: 15000 }, async () => {
  const root = await mkdtemp(join(tmpdir(), 'community-codex-checkpoint-'));
  const received=[];
  const server=createServer(async(req,res)=>{
    let body=''; for await(const chunk of req) body+=chunk;
    received.push({path:req.url,body:JSON.parse(body)});
    res.writeHead(200,{'content-type':'application/json'});res.end(JSON.stringify({isError:false, content:[{type:'text',text:JSON.stringify(scenario === 'continue-generation'
      ? {status:'continue_generation',instruction:'自行审阅，继续制作 PPTX'} : {status:'awaiting_user_input'})}]}));
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const completion = scenario !== 'final-only'
    ? `send({id:900,method:'item/tool/requestUserInput',params:{threadId:'t1',turnId:'u1',itemId:'q1',questions:[{id:'style',question:'选择风格',options:[{label:'推荐',description:'蓝色'}]}]}});`
    : `send({method:'item/completed',params:{threadId:'t1',turnId:'u1',item:{type:'agentMessage',id:'commentary',phase:'commentary',text:'内部执行细节'}}});
       send({method:'item/completed',params:{threadId:'t1',turnId:'u1',item:{type:'agentMessage',id:'final',phase:'final_answer',text:'已完成，文件见附件。'}}});
       send({method:'turn/completed',params:{threadId:'t1',turnId:'u1',turn:{status:'completed'}}});`;
  const code=fakeServer.replace("send({ method: 'turn/completed', params: { threadId: 't1', turnId: 'u1', turn: { status: 'completed' } } });",completion)
    .replace("} else send({ id: m.id, result: {} });", `} else if(m.method==='turn/interrupt') {
       send({id:m.id,result:{}});send({method:'turn/completed',params:{threadId:'t1',turnId:'u1',turn:{status:'interrupted'}}});
     } else send({ id: m.id, result: {} });`);
  const serverCode = code.replace("if (m.id === undefined) return;", `if(m.id===900 && m.result) {
      fs.writeFileSync('answers.json',JSON.stringify(m.result));
      send({method:'turn/completed',params:{threadId:'t1',turnId:'u1',turn:{status:'completed'}}});
      return;
    } if (m.id === undefined) return;`);
  try {
    await writeFile(join(root,'app-server'),serverCode);
    const {out,requests}=await runBridge(root,{},'http://127.0.0.1:'+server.address().port+'/');
    const terminal=out.trim().split('\n').map(JSON.parse).find(e=>e.event==='message.completed');
    assert.ok(terminal,out);
    if(scenario==='checkpoint') {
      assert.deepEqual(received,[{path:'/worker/tools/call',body:{name:'request_user_input',arguments:{questions:[{question:'选择风格',options:['推荐：蓝色']}]}}}]);
      assert.ok(requests.some(r=>r.method==='turn/interrupt'));
      assert.equal(requests.some(r=>r.method===undefined),false,'must not fabricate user answers');
    } else if (scenario === 'continue-generation') {
      assert.deepEqual(JSON.parse(await readFile(join(root,'answers.json'),'utf8')), {answers:{style:{answers:['自行审阅，继续制作 PPTX']}}});
      assert.equal(requests.some(r=>r.method==='turn/interrupt'),false);
    } else assert.deepEqual(terminal.data.blocks,[{type:'markdown',text:'已完成，文件见附件。'}]);
  } finally {server.closeAllConnections();server.close();await rm(root,{recursive:true,force:true});}
});
