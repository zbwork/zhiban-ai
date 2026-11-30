import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root);
const load = name => import(pathToFileURL(join(root, `dist/desktop/${name}.js`)));
const { LocalSupervisor } = await load('supervisor');
const { LocalLedger } = await load('ledger');
const { ArtifactStore } = await load('artifacts');
const { localTools } = await load('tools');
const { DesktopBroker } = await load('broker');
const { verifyLocalDeliverables, declareDeliverables } = await load('deliverables');
const identity = { tenant: 't', account: 'a', device: 'd', loginSession: 's' };
const requirement = { name: 'result.txt', mime: 'text/plain', min_bytes: 1, text_contains: ['完整内容'] };

test('checkpoint completes the conversational turn; resumed delivery remains mandatory and validates content', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'zhiban-confirmation-'));
  const ledger = new LocalLedger(join(dir, 'tasks.sqlite'));
  const store = new ArtifactStore(join(dir, 'private'));
  const workspace = join(dir, 'workspace'); await mkdir(workspace);
  const checkpoint = localTools({ privateRoot: dir, artifacts: store, brokerPort: 9 }).find(t => t.name === 'request_user_input');
  let mode = 'checkpoint';
  const frames = [];
  let supervisor;
  supervisor = new LocalSupervisor({ identity, ledger, requireDeliveryDeclaration: true,
    validateLease: async () => true, onApproval: () => {}, onEvent: event => frames.push(event.frame),
    verifyDeliverables: run => verifyLocalDeliverables(run, store),
    engine: { cancel: async () => {}, stop: async () => {}, run: async turn => {
      const run = supervisor.get(turn.task.run);
      declareDeliverables(run, [requirement]); run.attemptedFileDelivery = true;
      if (mode !== 'missing') await checkpoint.call(run, { question: '确认方案后继续？', options: ['按推荐继续'] }, turn.signal);
      if (['mismatch', 'success'].includes(mode)) {
        await writeFile(join(workspace, 'result.txt'), mode === 'success' ? '完整内容' : '不完整');
        const owner = { ...identity, employee: 'e', conversation: 'c', run: turn.task.run };
        run.artifacts.push(await store.publish(owner, workspace, 'result.txt', 'text/plain'));
        if (mode === 'success') run.awaitingUserInput = undefined;
      }
      turn.onFrame({ event: 'message.completed', data: { message_id: turn.task.messageId, blocks: [{type:'markdown',text:'阶段已结束'}] } });
      return { kind: 'completed' };
    } },
  });
  try {
    for (const [index, value, expected] of [[1,'checkpoint','message.completed'],[2,'missing','message.failed'],[3,'mismatch','message.failed'],[4,'success','message.completed']]) {
      mode = value;
      const task = { ...identity, run: `r${index}`, messageId: `m${index}`, employee: 'e', conversation: 'c', fence: 1, expiresAt: Date.now()+60000, source: 'desktop', message: '生成PPT', model: 'fixture', engine: 'codex_app_server' };
      await supervisor.accept(task, { workspace, persona: '', history: '', protocol: 'openai-compatible' });
      await supervisor.get(task.run).done;
      const last = frames.at(-1);
      assert.equal(last.event, expected, value);
      if (value === 'checkpoint') assert.match(JSON.stringify(last.data.blocks), /确认方案后继续/);
      if (value === 'missing') assert.equal(last.data.error_code, 'zap.deliverable_missing');
      if (value === 'mismatch') assert.equal(last.data.error_code, 'zap.deliverable_content_mismatch');
      assert.equal(ledger.get(task.run).status, expected === 'message.completed' ? 'completed' : 'failed');
    }
  } finally { await supervisor.stop(); ledger.close(); await rm(dir, {recursive:true,force:true}); }
});

test('broker permits preparation writes without delivery declarations, but still guards publication', async () => {
  const { z } = await import(pathToFileURL(join(root, 'node_modules/zod/index.js')));
  let writes = 0;
  const run = { task: {run:'r'}, awaitingUserInput: {questions:[{question:'继续？',options:[]}]}, requireDeliveryDeclaration:true, controller:new AbortController(), policy:{execute:async(_intent, execute)=>execute(new AbortController().signal)} };
  const broker = new DesktopBroker({supervisor:()=>({authorize:()=>run}), tools:['write_file','publish_artifact'].map(name=>({name,operation:'write',description:'',schema:z.object({}),inputSchema:{},call:async()=>{writes++;return {ok:true};}})), model:async()=>{throw Error('unused');}});
  const base = await broker.listen();
  const call = async name => (await fetch(base+'/worker/tools/call',{method:'POST',headers:{authorization:'Bearer test','content-type':'application/json'},body:JSON.stringify({name,arguments:{}})})).json();
  try {
    const written = await call('write_file');
    assert.equal(written.isError,false); assert.equal(writes,1); assert.equal(run.awaitingUserInput,undefined);
    assert.equal(run.deliverables,undefined);
    const published = await call('publish_artifact');
    assert.equal(published.isError,true); assert.equal(writes,1);
  } finally {await broker.close();}
});

test('confirmation transports five independent questions without bundling their options', async () => {
  const checkpoint = localTools({privateRoot:'/unused',artifacts:{},brokerPort:9}).find(t=>t.name==='request_user_input');
  // MCP rejects the whole tool catalog if any inputSchema has a union at its root.
  assert.equal(checkpoint.inputSchema.type, 'object');
  assert.equal(checkpoint.inputSchema.anyOf, undefined);
  assert.throws(() => checkpoint.schema.parse({}));
  assert.throws(() => checkpoint.schema.parse({question:'继续？',questions:[{question:'继续？'}]}));
  const questions = [
    {question:'风格',options:['corporate','minimal']},
    {question:'受众（已指定投资人）',options:['确认投资人']},
    {question:'页数（已指定12页）',options:['确认12页']},
    {question:'审阅大纲',options:['是','否']},
    {question:'审阅提示词',options:['是','否']},
  ];
  const input = checkpoint.schema.parse({questions});
  const run = {};
  const result = await checkpoint.call(run,input,new AbortController().signal);
  assert.deepEqual(run.awaitingUserInput,{questions});
  assert.deepEqual(result.questions,questions);
});

test('presentation skill performs outline and prompt reviews internally, without putting delivery on hold', async () => {
  const checkpoint = localTools({privateRoot:'/unused', artifacts:{}, brokerPort:9}).find(t => t.name === 'request_user_input');
  const run = { config: { presentationSkill: true } };
  const signal = new AbortController().signal;
  for (const question of ['采用推荐风格并审阅大纲？', '准备生成逐页画面提示词吗？']) {
    const result = await checkpoint.call(run, { question, options:['是（推荐）', '否'] }, signal);
    assert.equal(result.status, 'continue_generation');
    assert.equal(run.awaitingUserInput, undefined);
  }
  for (const [reason, question] of [
    ['explicit_user_review', '你要求先确认提纲，是否采用这一版？'],
    ['missing_required_input', '请提供指定的模板文件'],
    ['other_task', '这次网页原型采用哪种布局？'],
  ]) {
    const result = await checkpoint.call(run, { reason, question }, signal);
    assert.equal(result.status, 'awaiting_user_input');
    assert.deepEqual(run.awaitingUserInput.questions, [{question, options:[]}]);
  }
});
