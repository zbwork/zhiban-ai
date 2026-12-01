import { errorInfo, rolloutAccessDenied } from './codex-error-info.mjs';
import { visibleResult } from './codex-visible-result.mjs';
/** Version-pinned adapter; Codex owns macOS sandboxing, Windows uses the host adapter. */
import { openCodexTransport } from './codex-transport.mjs';
import { startCodexBrokerRelay } from './codex-broker-relay.mjs';
import { readFile, writeFile, rename } from 'node:fs/promises';
let input = '';
for await (const chunk of process.stdin) { input += chunk; if (input.length > 1_000_000) process.exit(2); }
const turn = JSON.parse(input);
const relay = await startCodexBrokerRelay({ baseURL: process.env.LOCAL_AGENT_BROKER_URL });
const emit = (event, data) => process.stdout.write(JSON.stringify({ event, data: { message_id: turn.messageId, ...data } }) + '\n');
const conf = {
  model_provider: 'zhiban',
  'model_providers.zhiban.name': 'Zhiban local run',
  'model_providers.zhiban.base_url': relay.url + '/llmgw/v1/by-key',
  'model_providers.zhiban.wire_api': 'responses',
  'model_providers.zhiban.env_key': 'LOCAL_AGENT_BROKER_KEY',
  // Codex defaults (as the desktop client): transient 5xx/connection failures and dropped streams
  // resend the same model request; tool calls are never replayed by these retries.
  'model_providers.zhiban.request_max_retries': 4,
  'model_providers.zhiban.stream_max_retries': 5,
  'model_providers.zhiban.requires_openai_auth': false,
  'mcp_servers.local.url': relay.url + '/worker/mcp',
  'mcp_servers.local.bearer_token_env_var': 'LOCAL_AGENT_BROKER_KEY',
  'mcp_servers.local.tool_timeout_sec': 420,
  'mcp_servers.local.startup_timeout_sec': 30,
  'mcp_servers.local.required': true,
  // This exact host-owned server enforces LocalPolicy itself; avoid a second MCP approval layer.
  'mcp_servers.local.default_tools_approval_mode': 'approve',
  // The native Windows shell opens NUL inside the AppContainer and fails before spawn.
  // The local MCP shell supplies pipes and applies the same host tool approval policy.
  ...(process.platform === 'win32' ? { 'features.shell_tool': false, 'features.unified_exec': false } : {}),
  web_search: 'disabled',
  // Login shells run path_helper on macOS and replace the bundled Python PATH.
  allow_login_shell: false,
  ...Object.fromEntries(
    ['PATH', 'HOME', 'TMPDIR', 'TEMP', 'TMP', 'NODE_PATH', 'NODE_OPTIONS', 'ZHIBAN_MODULE_ROOT', 'PLAYWRIGHT_BROWSERS_PATH', 'PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD', 'PYTHONDONTWRITEBYTECODE', 'PYTHONNOUSERSITE'].flatMap(name =>
      process.env[name] ? [[`shell_environment_policy.set.${name}`, process.env[name]]] : [])),
  check_for_update_on_startup: false,
};
const argv = [];
for (const [key, value] of Object.entries(conf)) argv.push('-c', `${key}=${JSON.stringify(value)}`);
const transport = await openCodexTransport(turn.binary, { cwd: turn.cwd, config: argv });
const child = transport.child;
const pending = new Map();
const tools = new Map();
const texts = new Map();
const finalTexts = new Map();
let waitingForUser = false;
let next = 0, threadId, turnId, ended = false, usage, failureInfo;
const send = (message) => transport.send(message);
const request = (method, params) => new Promise((resolve, reject) => {
  const id = ++next; pending.set(id, {resolve,reject}); send({id,method,params});
});
const finish = (kind, code = 'zap.local_execution_failed') => {
  if (ended) return;
  ended = true;
  for (const [id,name] of tools) emit('message.tool_result', {tool_call_id:id,tool_name:name,tool_status:'failed',tool_result:'工具调用已中断，结果未确认。'});
  const incomplete = tools.size > 0;
  tools.clear();
  if (kind === 'completed' && !incomplete) emit('message.completed', {role:'assistant',blocks:[...(finalTexts.size ? finalTexts : new Map([...texts].slice(-1))).values()].map(text=>({type:'markdown',text})), ...(usage ? {usage}: {})});
  else if (kind === 'interrupted') emit('message.cancelled', {...(usage ? {usage}: {})});
  else emit('message.failed', {error_code:code,error_message:'本机执行未完整结束，请检查已有结果。',...(usage ? {usage}: {}),...(failureInfo?{engine_error:failureInfo}:{})});
  transport.close();
};
const itemName = (item) => item.type === 'mcpToolCall' ? `mcp__${item.server}__${item.tool}` : `codex.${item.type}`;
const toolTypes = new Set(['mcpToolCall','commandExecution','fileChange','dynamicToolCall']);
const handle = (message) => {
  if (message.id !== undefined && !message.method) {
    const p=pending.get(message.id); pending.delete(message.id);
    if (message.error) {
      // Keep RPC error details local. The caller can distinguish a Windows
      // rollout lookup failure before a turn starts from a failed turn.
      p?.reject(new Error('app_server_request_failed', { cause: message.error }));
    } else p?.resolve(message.result);
    return;
  }
  if (message.id !== undefined) {
    const method=message.method;
    const post = async (path, body) => {
      const response = await fetch(relay.url + path, {method:'POST',headers:{authorization:'Bearer '+process.env.LOCAL_AGENT_BROKER_KEY,'content-type':'application/json'},body:JSON.stringify(body)});
      if (!response.ok) throw Error('host_request_failed');
      return response.json();
    };
    if (method === 'item/commandExecution/requestApproval' || method === 'item/fileChange/requestApproval') {
      void post('/worker/codex/approval', {kind:method.includes('commandExecution')?'command':'file',args:message.params ?? {}})
        .then(result=>send({id:message.id,result}),()=>send({id:message.id,result:{decision:'decline'}}));
    } else if (method === 'item/tool/requestUserInput') {
      const questions=(message.params?.questions ?? []).map(q=>({question:q.question,options:(q.options ?? []).map(o=>o.label+(o.description?'：'+o.description:''))}));
      void post('/worker/tools/call',{name:'request_user_input',arguments:{questions}}).then(async result=>{
        if(result.isError) throw Error('invalid_confirmation');
        const text = result.content?.find(block => block.type === 'text')?.text;
        const checkpoint = text ? JSON.parse(text) : undefined;
        if (checkpoint?.status === 'continue_generation') {
          // Return the host policy to Codex, without choosing or approving an option.
          const answers = Object.fromEntries(message.params.questions.map(q => [q.id, {answers:[checkpoint.instruction]}]));
          send({id:message.id,result:{answers}});
          return;
        }
        waitingForUser=true;
        // Preserve the questions as a checkpoint; never fabricate user answers.
        tools.delete(message.params.itemId);
        await request('turn/interrupt',{threadId:message.params.threadId,turnId:message.params.turnId});
      }).catch(()=>{finish('failed');child.kill();});
    } else send({id:message.id,error:{code:-32601,message:'Unsupported client request'}});
    return;
  }
  const p=message.params ?? {};
  if (p.threadId && threadId && p.threadId!==threadId) return;
  if (p.turnId && turnId && p.turnId!==turnId) return;
  if (ended) return;
  if (message.method === 'item/agentMessage/delta') {
    const old=texts.get(p.itemId) ?? ''; texts.set(p.itemId,old+p.delta);
    emit('message.block.delta',{block_index:[...texts.keys()].indexOf(p.itemId),block_delta:{type:'markdown',text:p.delta}});
  } else if (message.method === 'item/reasoning/summaryTextDelta') emit('message.reasoning',{reasoning:p.delta});
  else if (message.method === 'item/started' && toolTypes.has(p.item?.type)) {
    const item=p.item, name=itemName(item); tools.set(item.id,name);
    emit('message.tool_call',{tool_call_id:item.id,tool_name:name,tool_status:'running',tool_args:JSON.stringify(item.arguments ?? item.command ?? item.changes ?? {})});
  } else if (message.method === 'item/completed') {
    const item=p.item ?? {};
    if (item.type === 'agentMessage') {
      if (item.phase === 'final_answer' && item.text) finalTexts.set(item.id,item.text);
      const old=texts.get(item.id) ?? '';
      if (!old && item.text) {texts.set(item.id,item.text);emit('message.block.delta',{block_index:[...texts.keys()].indexOf(item.id),block_delta:{type:'markdown',text:item.text}});}
    }
    if (tools.has(item.id)) {
      const name=tools.get(item.id);tools.delete(item.id);
      const success=item.status==='completed' && !item.error && item.result?.isError!==true && (item.exitCode===undefined || item.exitCode===null || item.exitCode===0);
      emit('message.tool_result',{tool_call_id:item.id,tool_name:name,tool_status:success?'succeeded':'failed',tool_result:JSON.stringify(visibleResult(item.result) ?? item.error ?? {status:item.status,exitCode:item.exitCode,output:item.aggregatedOutput}).slice(0,2000)});
    }
  } else if (message.method==='thread/tokenUsage/updated') {
    const u=p.tokenUsage?.total ?? p.tokenUsage?.last;
    if (u) { usage={input_tokens:u.inputTokens ?? 0,output_tokens:u.outputTokens ?? 0,total_tokens:u.totalTokens ?? 0,model:turn.model}; emit('local.usage',{usage}); }
  } else if (message.method==='error') failureInfo=errorInfo(p.error);
  else if (message.method==='turn/completed') { if(p.turn?.error)failureInfo=errorInfo(p.turn.error); finish(waitingForUser && p.turn?.status==='interrupted' ? 'completed' : p.turn?.status); }
};
transport.events.on('message',message=>{try{handle(message);}catch{finish('failed');child.kill();}});
transport.events.on('invalid',()=>{finish('failed');child.kill();});
child.on('error',()=>finish('failed'));
child.on('exit',()=>{
  relay.close();
  if(!ended) finish('failed');
  for(const p of pending.values())p.reject(new Error('process_exit'));
  pending.clear();
});
try {
 await request('initialize',{clientInfo:{name:'zhiban_local',version:'1.0.0'}});
 send({method:'initialized',params:{}});
 // Configure only this isolated CODEX_HOME; the platform image tool owns its interface and billing.
 await request('skills/config/write',{name:'imagegen',enabled:false});
 // Selected skills use Codex's own discovery and explicit selection, as the desktop client does:
 // the package root becomes an extra skill root and each discovered SKILL.md is a structured input.
 const skillInputs=[];
 if (turn.skillsDir) {
   await request('skills/extraRoots/set',{extraRoots:[turn.skillsDir]});
   const listed=await request('skills/list',{cwds:[turn.cwd],forceReload:true});
   const prefix=turn.skillsDir.replace(/[\\/]+$/,'');
   for (const skill of (listed?.data ?? []).flatMap(entry=>entry.skills ?? [])) {
     const path=typeof skill.path==='string'?skill.path:'';
     if (!skill.enabled || !(path.startsWith(prefix+'/') || path.startsWith(prefix+'\\')) || skillInputs.some(item=>item.path===path)) continue;
     skillInputs.push({type:'skill',name:skill.name,path});
   }
 }
 let saved;
 if (turn.statePath) { try { saved=JSON.parse(await readFile(turn.statePath,'utf8')); } catch (error) { if(error.code!=='ENOENT')throw error; } }
 // Keep Codex's own base prompt (as the desktop client does); the employee persona and local rules are developer instructions.
 const options={model:turn.model,modelProvider:'zhiban',cwd:turn.cwd,approvalPolicy:turn.mode==='full'?'never':'on-request',sandbox:turn.mode==='full'?'danger-full-access':'read-only',developerInstructions:turn.instructions};
 // Always override connection config: each run has a fresh broker URL/capability.
 let start;
 if (saved?.threadId) {
   try {
     start=await request('thread/resume',{...options,threadId:saved.threadId,config:conf});
   } catch (error) {
     if (!rolloutAccessDenied(error.cause)) throw error;
     // The new AppContainer cannot resolve the previous container's rollout.
     // No turn or tool has started. Keep the host workspace and history, and
     // let Codex create a new native thread with the same permissions.
     options.developerInstructions += '\n若本轮引用此前内容，先调用 read_conversation_history 读取当前会话记录。';
   }
 }
 start ??= await request('thread/start',{...options,ephemeral:!turn.statePath});
 threadId=start.thread.id;
 // A resumed thread already carries the injected skill instructions; select each skill once per thread.
 const injected=new Set(saved?.threadId===threadId && Array.isArray(saved.skills)?saved.skills:[]);
 const selected=skillInputs.filter(item=>!injected.has(item.path));
 if(turn.statePath){await writeFile(turn.statePath+'.tmp',JSON.stringify({threadId,skills:[...injected,...selected.map(item=>item.path)]}),{mode:0o600});await rename(turn.statePath+'.tmp',turn.statePath);}
 const result=await request('turn/start',{threadId,input:[...selected,{type:'text',text:turn.prompt}],model:turn.model,...(turn.effort?{effort:turn.effort}:{})});
 turnId=result.turn.id;
} catch { finish('failed');child.kill(); }
