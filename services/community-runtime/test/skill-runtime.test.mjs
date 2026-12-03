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
const { materializeSkills, skillRuntime } = await import(pathToFileURL(join(root,'dist/desktop/skill-runtime.js')));
const { localTools } = await import(pathToFileURL(join(root,'dist/desktop/tools.js')));
const { historyGuide } = await import(pathToFileURL(join(root,'dist/desktop/history.js')));

test('published files report contract mismatches before finalization and accept corrected content', async()=>{
  const {ArtifactStore}=await import(pathToFileURL(join(root,'dist/desktop/artifacts.js')));
  const {verifyLocalDeliverables}=await import(pathToFileURL(join(root,'dist/desktop/deliverables.js')));
  const temp=await realpath(await mkdtemp(join(tmpdir(),'readyagent-publish-feedback-')));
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

test('fixed Office renderer produces PDF through confinement and rejects unsafe paths and overwrite', {timeout:240000, skip:!['darwin', 'win32'].includes(process.platform) || !skillRuntime(root).pythonRoot}, async()=>{
  const {officeRenderTool}=await import(pathToFileURL(join(root,'dist/desktop/office-render.js')));
  const {execFileSync}=await import('node:child_process');
  const temp=await realpath(await mkdtemp(join(tmpdir(),'readyagent-render-test-')));
  try{
    const workspace=join(temp,'workspace'),state=join(temp,'private');await mkdir(workspace);await mkdir(state);
    execFileSync(join(skillRuntime(root).pythonRoot,process.platform==='win32'?'python.exe':'bin/python3'),['-c','from pptx import Presentation; import sys; p=Presentation(); s=p.slides.add_slide(p.slide_layouts[5]); s.shapes.title.text="Editable rendering test"; p.save(sys.argv[1])',join(workspace,'input.pptx')]);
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

test('community JSON history survives bootstrap', () => {
  const history=JSON.stringify([{role:'user',content:'做一份可编辑 PPT'},{role:'assistant',content:'请确认方案'}]);
  assert.match(historyGuide(history), /做一份可编辑 PPT/);
});

test('Windows workspace runs cmd, lists attachments and reads workbook cells with on-demand Python', { skip: !windows }, async () => {
  const temp = await mkdtemp(join(tmpdir(), 'readyagent-workbook-'));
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
  const temp=await mkdtemp(join(tmpdir(),'readyagent-skill-runtime-'));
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
