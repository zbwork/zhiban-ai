import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, readdir, rm, symlink, realpath } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createServer } from 'node:http';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { randomUUID } from 'node:crypto';
import { pathToFileURL } from 'node:url';
const windows = process.platform === 'win32';
const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
const { materializeSkills } = await import(pathToFileURL(join(root,'dist/desktop/skill-runtime.js')));
const { localTools } = await import(pathToFileURL(join(root,'dist/desktop/tools.js')));
const { historyGuide } = await import(pathToFileURL(join(root,'dist/desktop/history.js')));
const { codexSessionKey } = await import(pathToFileURL(join(root,'dist/desktop/codex-engine.js')));

test('published files report contract mismatches before finalization and accept corrected content', async()=>{
  const {ArtifactStore}=await import(pathToFileURL(join(root,'dist/desktop/artifacts.js')));
  const {verifyLocalDeliverables}=await import(pathToFileURL(join(root,'dist/desktop/deliverables.js')));
  const temp=await realpath(await mkdtemp(join(tmpdir(),'zhiban-publish-feedback-')));
  try {
    const workspace=join(temp,'workspace'),privateRoot=join(temp,'private');await mkdir(workspace);await mkdir(privateRoot);
    const artifacts=new ArtifactStore(join(privateRoot,'artifacts'));
    const run={task:{tenant:'t',account:'a',device:'d',employee:'e',conversation:'c',run:'r'},config:{workspace},artifacts:[],artifactsChanged(){}};
    const all=localTools({privateRoot,artifacts,brokerPort:34567});const declare=all.find(t=>t.name==='declare_deliverables'),publish=all.find(t=>t.name==='publish_artifact');
    const signal=new AbortController().signal;
    await declare.call(run,{files:[{name:'report.md',mime:'text/markdown',min_bytes:5,text_contains:['PPTX checked']}]},signal);
    await writeFile(join(workspace,'report.md'),'PPTX generated');
    const bad=await publish.call(run,{path:'report.md',mime:'text/markdown'},signal);
    assert.equal(publish.isError(bad),true);assert.deepEqual(bad.delivery_issues[0].missing_text,['PPTX checked']);
    assert.ok(bad.local_artifact);await assert.rejects(verifyLocalDeliverables(run,artifacts),{code:'local.deliverable_content_mismatch'});
    await writeFile(join(workspace,'report.md'),'PPTX generated. PPTX checked');
    const good=await publish.call(run,{path:'report.md',mime:'text/markdown'},signal);
    assert.equal(publish.isError(good),false);assert.deepEqual(good.delivery_issues,[]);
    await verifyLocalDeliverables(run,artifacts);
  }finally{await rm(temp,{recursive:true,force:true});}
});

test('fixed Office renderer produces PDF through confinement and rejects unsafe paths and overwrite', {timeout:240000, skip:!['darwin', 'win32'].includes(process.platform)}, async()=>{
  const {officeRenderTool}=await import(pathToFileURL(join(root,'dist/desktop/office-render.js')));
  const {execFileSync}=await import('node:child_process');
  const temp=await realpath(await mkdtemp(join(tmpdir(),'zhiban-render-test-')));
  try{
    const workspace=join(temp,'workspace'),state=join(temp,'private');await mkdir(workspace);await mkdir(state);
    execFileSync(join(root,`native/python-${process.platform}-${process.arch}`,process.platform==='win32'?'python.exe':'bin/python3'),['-c','from pptx import Presentation; import sys; p=Presentation(); s=p.slides.add_slide(p.slide_layouts[5]); s.shapes.title.text="Editable rendering test"; p.save(sys.argv[1])',join(workspace,'input.pptx')]);
    const tool=officeRenderTool({privateRoot:state,brokerPort:34567});const run={config:{workspace},policy:{mode:'assist'}};
    const result=await tool.call(run,{path:'input.pptx',output_path:'review/output.pdf'},new AbortController().signal);
    assert.ok(result.bytes>1000);assert.equal((await readFile(join(workspace,'review/output.pdf'))).subarray(0,5).toString(),'%PDF-');
    const original=await readFile(join(workspace,'review/output.pdf'));
    await assert.rejects(tool.call(run,{path:'input.pptx',output_path:'review/output.pdf'},new AbortController().signal));
    assert.deepEqual(await readFile(join(workspace,'review/output.pdf')),original);
    await writeFile(join(state,'secret.pptx'),'private');
    const escape = process.platform==='win32' ? 'escape/secret.pptx' : 'escape.pptx';
    if(process.platform==='win32') await symlink(state,join(workspace,'escape'),'junction');
    else await symlink(join(state,'secret.pptx'),join(workspace,'escape.pptx'));
    await assert.rejects(tool.call(run,{path:escape,output_path:'escape.pdf'},new AbortController().signal));
    await assert.rejects(tool.call(run,{path:'../private/secret.pptx',output_path:'escape.pdf'},new AbortController().signal));
  }finally{await rm(temp,{recursive:true,force:true});}
});

test('community JSON history survives bootstrap and session identity survives helper rotation', () => {
  const history=JSON.stringify([{role:'user',content:'做一份可编辑 PPT'},{role:'assistant',content:'请确认方案'}]);
  assert.match(historyGuide(history), /做一份可编辑 PPT/);
  const turn={task:{tenant:'t',account:'a',device:'d',conversation:'c',loginSession:'s1',model:'gpt-6-astra',message:'做一份可编辑 PPT'},workspace:'/workspace',persona:'xiaozhi',protocol:'openai-compatible',history:'[]'};
  assert.equal(codexSessionKey(turn),codexSessionKey({...turn,history,task:{...turn.task,loginSession:'s2',message:'确认'}}));
  assert.notEqual(codexSessionKey(turn),codexSessionKey({...turn,workspace:'/different'}));
  assert.notEqual(codexSessionKey(turn),codexSessionKey({...turn,persona:'different'}));
});

test('Windows workspace runs cmd, lists attachments and reads workbook cells with bundled Python', { skip: !windows }, async () => {
  const temp = await mkdtemp(join(tmpdir(), 'zhiban-workbook-'));
  const workspace = join(temp, 'workspace');
  const privateRoot = join(temp, 'private');
  try {
    await mkdir(join(workspace, 'attachments-test'), { recursive: true });
    await mkdir(privateRoot);
    const shell = localTools({packageRoot: root, privateRoot, brokerPort: 34567, artifacts: {},
      moduleRoot: join(root, 'node_modules'), runtimeReadRoots: [join(root, 'node_modules')]}).find(tool => tool.name === 'local_shell');
    const run = { config: {workspace}, policy: {mode:'full'} };
    const call = async (command, extra = {}) => {
      const result = await shell.call(run, {command, timeout_ms: 15000, ...extra}, new AbortController().signal);
      assert.equal(result.code, 0, JSON.stringify(result));
      return result.stdout;
    };
    assert.equal((await call('cmd /c echo hello')).trim(), 'hello');
    const script = [
      'from openpyxl import Workbook, load_workbook',
      "path = 'attachments-test/题库.xlsx'",
      'book = Workbook()',
      "book.active.append(['题号', '分数'])",
      'book.active.append([1, 42])',
      'book.save(path)',
      'sheet = load_workbook(path, read_only=True).active',
      'print(sheet["B1"].value, sheet["B2"].value)',
    ].join('\n');
    await writeFile(join(workspace, 'verify.py'), script);
    assert.equal((await call('python verify.py', {workspace_runtime:'python', timeout_ms:60000})).trim(), '分数 42');
    assert.match(await call('dir attachments-test'), /题库\.xlsx/);
  } finally {
    await rm(temp, {recursive:true, force:true});
  }
});

test('complete skill package runs in actual confined shell without private-state access', async () => {
  const temp=await mkdtemp(join(tmpdir(),'zhiban-skill-runtime-'));
  try {
    const state=join(temp,'state'), source=join(state,'skills'), workspace=join(temp,'workspace');
    await mkdir(join(source,'demo','scripts'),{recursive:true});await mkdir(workspace);
    await writeFile(join(source,'demo','SKILL.md'),'unchanged skill');
    await writeFile(join(source,'demo','scripts','check.py'), 'import pptx, lxml, PIL, fitz, fontTools, uharfbuzz, pathops, yaml, flask\nprint("skill-runtime-ok")');
    await writeFile(join(state,'secret'),'private');
    const skills=await materializeSkills(source,state);
    assert.equal(skills,await materializeSkills(source,state));
    const run={config:{workspace,skillsDir:skills},policy:{mode:'assist'}};
    const tools=localTools({packageRoot:root,privateRoot:state,artifacts:{},brokerPort:34567});
    const read=await tools.find(t=>t.name==='read_skill_file').call(run,{skill_code:'demo',path:'SKILL.md'},new AbortController().signal);
    assert.equal(read.skill_dir,await realpath(join(skills,'demo')));
    await assert.rejects(tools.find(t=>t.name==='read_skill_file').call(run,{skill_code:'demo',path:'references/missing.md'},new AbortController().signal),{code:'local.skill_file_missing'});
    const shell=tools.find(t=>t.name==='local_shell');
    const command=`python3 '${read.skill_dir}/scripts/check.py'`;
    const result=await shell.call(run,{command,timeout_ms:60000},new AbortController().signal);
    assert.equal(result.code,0, result.stderr);assert.match(result.stdout,/skill-runtime-ok/);
    const search=await shell.call(run,{command:'rg --version',timeout_ms:10000},new AbortController().signal);
    assert.equal(search.code,0,search.stderr);assert.match(search.stdout,/ripgrep/);
    const denied=await shell.call(run,{command:`cat '${state}/secret'`,timeout_ms:10000},new AbortController().signal);
    assert.notEqual(denied.code,0);
    await symlink(state,join(source,'escape'),process.platform==='win32'?'junction':'dir');
    await assert.rejects(materializeSkills(source,state),{code:'local.invalid_skills_path'});
  } finally {await rm(temp,{recursive:true,force:true});}
});


// A Windows turn includes AppContainer setup and teardown around both the engine and its tool.
const resumeTurnTimeoutMs = windows ? 150000 : 50000;
test('real Codex resumes across helpers and the shell resolves bundled Python', {timeout:2 * resumeTurnTimeoutMs + 20000}, async () => {
  const temp=await realpath(await mkdtemp(join(tmpdir(),'zhiban-codex-resume-')));
  const employee=randomUUID(), state=join(temp,'state'), workspace=join(temp,'workspace');
  await mkdir(workspace); let requestCount=0, phase=0; const requests=[];
  const server=createServer(async(req,res)=>{
    const chunks=[];for await(const c of req)chunks.push(c);
    const body=JSON.parse(Buffer.concat(chunks));requests.push(body);requestCount++; const toolList=[...(body.tools??[]),...(body.input??[]).flatMap(i=>i.type==='additional_tools'?i.tools:[])];
    let item;
    if(phase===0 && requestCount===1){
      const tool=toolList.find(t=>t.name==='exec_command');
      const ns=toolList.find(t=>t.type==='namespace'&&t.tools?.some(x=>x.name==='exec_command'));
      const cmd=process.platform==='win32'
        ? 'python3 -c "import sys,pptx,fitz; print(bytes([110,97,116,105,118,101,45,112,121,116,104,111,110,45,111,107]).decode()); print(sys.executable)"'
        : 'python3 -c "import sys,pptx,fitz; print(\\"native-python-ok\\"); print(sys.executable)"';
      if(windows) {
        item={type:'custom_tool_call',id:'ct_shell',call_id:'call_shell',name:'exec',namespace:'functions',input:'text(await tools.mcp__local__local_shell('+JSON.stringify({command:cmd,workspace_runtime:'python'})+'));',status:'completed'};
      } else if(tool||ns) item={type:'function_call',id:'fc_native',call_id:'call_native',name:'exec_command',...(ns?{namespace:ns.name}:{}),arguments:JSON.stringify({cmd}),status:'completed'};
      else {
        const custom=toolList.find(t=>t.type==='custom'&&t.name==='exec');
        const customNs=toolList.find(t=>t.type==='namespace'&&t.tools?.some(x=>x.name==='exec'));
        assert.ok(custom||customNs,JSON.stringify(toolList));
        item={type:'custom_tool_call',id:'ct_native',call_id:'call_native',name:'exec',...(customNs?{namespace:customNs.name}:{}),input:'text(await tools.exec_command('+JSON.stringify({cmd})+'));',status:'completed'};
      }
    } else if(windows && phase===1 && requestCount===1) {
      item={type:'custom_tool_call', id:'ct_history', call_id:'call_history', name:'exec', namespace:'functions',
        input:'text(await tools.mcp__local__read_conversation_history({}));',status:'completed'};
    }else item={type:'message',id:'msg_'+requestCount,role:'assistant',status:'completed',content:[{type:'output_text',text:phase===0?'FIRST_TURN_CONTEXT':'SECOND_TURN_COMPLETE',annotations:[]}]};
    const response={id:'resp_'+requestCount,object:'response',status:'completed',model:'gpt-6-astra',output:[item],usage:{input_tokens:10,output_tokens:10,total_tokens:20}};
    const events=[['response.created',{response:{...response,status:'in_progress',output:[]}}],['response.output_item.added',{output_index:0,item}],['response.output_item.done',{output_index:0,item}],['response.completed',{response}]];
    res.writeHead(200,{'content-type':'text/event-stream'});res.end(events.map(([type,data],sequence_number)=>'event: '+type+'\ndata: '+JSON.stringify({type,sequence_number,...data})+'\n\n').join(''));
  });
  await new Promise(r=>server.listen(0,'127.0.0.1',r));
  const invoke=async(history,message)=>{
    const child=spawn(process.execPath,[join(root,'dist/desktop/community.js')],{env:Object.fromEntries(['HOME','USERPROFILE','SystemRoot','WINDIR','TEMP','TMP','LOCALAPPDATA'].filter(k=>process.env[k]).map(k=>[k,process.env[k]])),stdio:['pipe','pipe','pipe']});
    child.stderr.resume();const lines=createInterface({input:child.stdout});const events=[];
    const id=randomUUID();let broker,key;
    const send=v=>child.stdin.write(JSON.stringify(v)+'\n');
    try{return await new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>reject(new Error('timeout '+JSON.stringify(events.slice(-3)))),resumeTurnTimeoutMs);
      child.on('exit',code=>{clearTimeout(timer);reject(new Error('helper exit '+code));});
      lines.on('line',line=>{const e=JSON.parse(line);events.push(e);
        if(e.type==='ready') { broker=e.url; key=e.key; }
        if(windows && e.type==='approval')fetch(broker+'/app/runs/'+id+'/approvals/'+e.id,{method:'POST',headers:{authorization:'Bearer '+key,'content-type':'application/json'},body:JSON.stringify({revision:e.revision,approved:true,scope:'once'})}).catch(reject);
        if(e.type==='ready')send({type:'submit',id,employee,name:'test',messageId:randomUUID(),workspace,mode:'assist',engine:'codex_app_server',model:'gpt-6-astra',message,history,persona:'Test only.',route:{baseURL:'http://127.0.0.1:'+server.address().port,apiKey:'fixture-key',headers:{},protocol:'openai-compatible'}});
        if(e.type==='error'){clearTimeout(timer);reject(new Error(e.code));}
        if(e.type==='result'){clearTimeout(timer);resolve(e);}
      });send({type:'initialize',privateRoot:state,documentsRoot:join(temp,'documents')});
    });}finally{child.stdin.end();await new Promise(r=>child.once('exit',r));}
  };
  try{
    const first=await invoke('[]','ENVIRONMENT_TEST');assert.equal(first.frame.event,'message.completed',JSON.stringify(first));
    assert.ok(requests.some(r=>JSON.stringify((r.input??[]).filter(i=>i.type.endsWith('_output'))).includes('native-python-ok')),'native Python output returned to model: '+JSON.stringify(requests.flatMap(r=>(r.input??[]).filter(i=>i.type.endsWith('_output')))));
    const sessions=await readdir(join(state,'codex'));assert.equal(sessions.length,1);
    const saved=await readFile(join(state,'codex',sessions[0],'thread.json'),'utf8');
    phase=1;requestCount=0;const second=await invoke(JSON.stringify([{role:'user',content:'ENVIRONMENT_TEST'},{role:'assistant',content:'FIRST_TURN_CONTEXT'}]),'CONTINUE_TEST');
    assert.equal(second.frame.event,'message.completed',JSON.stringify(second));
    const resumed=await readFile(join(state,'codex',sessions[0],'thread.json'),'utf8');
    if (windows && resumed!==saved) {
      // A fresh AppContainer can require a new native rollout. The host still binds
      // its history tool to the original conversation and retains the session directory.
      assert.match(JSON.parse(resumed).threadId,/^[0-9a-f-]{36}$/);
      const outputs=requests.at(-1).input.filter(i=>i.type.endsWith('_output'));
      assert.ok(JSON.stringify(outputs).includes('FIRST_TURN_CONTEXT'));
    } else assert.equal(resumed,saved);
    assert.equal((await readdir(join(state,'codex'))).length,1);
    assert.ok(JSON.stringify(requests.at(-1).input).includes('FIRST_TURN_CONTEXT'));
    assert.equal(requests.at(-1).reasoning?.effort,'high');
  }finally{server.closeAllConnections();server.close();await rm(temp,{recursive:true,force:true});}
});
