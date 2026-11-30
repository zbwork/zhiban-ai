import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { mkdtemp, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { communityImageGenerator } from '../dist/desktop/community-image.js';
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jr1kAAAAASUVORK5CYII=', 'base64');
async function fixture(t, handler) {
 const cache = await mkdtemp(join(tmpdir(), 'community-image-'));
 const server = createServer(handler); await new Promise(r => server.listen(0, '127.0.0.1', r));
 t.after(async () => { server.closeAllConnections(); await new Promise(r=>server.close(r)); await rm(cache,{recursive:true,force:true}); });
 return {cache, route:{baseURL:`http://127.0.0.1:${server.address().port}/v1`,apiKey:'fixture-key',protocol:'openai-compatible',headers:{authorization:'wrong','x-api-key':'wrong',cookie:'secret'}}};
}
const body = {model:'gpt-image-2',prompt:'test slide',size:'1536x1024',operation_id:'a'.repeat(64)};
test('community image uses BYOK endpoint, caches across calls and process recreation without duplicate POSTs',async t=>{
 let calls=0;
 const {cache,route}=await fixture(t,async(req,res)=>{
  calls++;assert.equal(req.url,'/v1/images/generations'); assert.equal(req.headers.authorization,'Bearer fixture-key');
  assert.equal(req.headers['x-api-key'],undefined);assert.equal(req.headers.cookie,undefined);assert.equal(req.headers['idempotency-key'],body.operation_id);
  let data='';for await(const part of req)data+=part;assert.deepEqual(JSON.parse(data),{model:body.model,prompt:body.prompt,size:body.size,n:1});
  res.setHeader('content-type','application/json');res.end(JSON.stringify({data:[{b64_json:png.toString('base64')}]}));
 });
 const generate=communityImageGenerator(cache),signal=new AbortController().signal;
 const results=await Promise.all([generate(route,body,signal),generate(route,body,signal)]);
 for(const bytes of results)assert.deepEqual(bytes,png);
 assert.deepEqual(await communityImageGenerator(cache)(route,body,signal),png);assert.equal(calls,1);
});
test('failed or ambiguous generation never blindly retries and provider details stay private',async t=>{
 let calls=0;const {cache,route}=await fixture(t,(_req,res)=>{calls++;res.writeHead(401);res.end(JSON.stringify({error:{message:'fixture-key sensitive provider detail'}}));});
 const generate=communityImageGenerator(cache),signal=new AbortController().signal;
 await assert.rejects(generate(route,body,signal),{message:'model.authentication_failed'});
 await assert.rejects(generate(route,body,signal),{message:'local.media_reconcile_required'});assert.equal(calls,1);
});
test('redirects and untrusted returned resource URLs cannot receive the credential',async t=>{
 let calls=0;const {cache,route}=await fixture(t,(_req,res)=>{calls++;res.writeHead(302,{location:'/steal'});res.end();});
 await assert.rejects(communityImageGenerator(cache)(route,body,new AbortController().signal),{message:'model.connection_failed'});assert.equal(calls,1);
});
test('rejects invalid image bytes and private returned image addresses',async t=>{
 let privateUrl=false; const {cache,route}=await fixture(t,(_req,res)=>res.end(JSON.stringify({data:[privateUrl?{url:'https://127.0.0.1/private'}:{b64_json:Buffer.from('not an image').toString('base64')}]})));
 const generate=communityImageGenerator(cache),signal=new AbortController().signal;
 await assert.rejects(generate(route,body,signal),{message:'local.image_invalid'});
 privateUrl=true;await assert.rejects(generate(route,{...body,operation_id:'b'.repeat(64)},signal),{message:'local.resource_download_failed'});
});
test('cancellation aborts a pending image request and does not resubmit',async t=>{
 let started;const ready=new Promise(r=>started=r);let calls=0;
 const {cache,route}=await fixture(t,()=>{calls++;started();});const generate=communityImageGenerator(cache);const abort=new AbortController();
 const request=generate(route,body,abort.signal);await ready;abort.abort();
 await assert.rejects(request,{message:'local.run_cancelled'});
 await assert.rejects(generate(route,body,new AbortController().signal),{message:'local.media_reconcile_required'});assert.equal(calls,1);
});
test('native image tool publishes a nested PNG and reports decoded dimensions instead of requested dimensions',async t=>{
 const {imageTools}=await import('../dist/desktop/image.js');
 const {ArtifactStore}=await import('../dist/desktop/artifacts.js');
 const {LocalLedger}=await import('../dist/desktop/ledger.js');
 const {randomUUID}=await import('node:crypto');
 const {readFile}=await import('node:fs/promises');
 const privateRoot=await mkdtemp(join(tmpdir(),'community-image-private-'));
 const workspace=await mkdtemp(join(tmpdir(),'community-image-workspace-'));
 const ledger=new LocalLedger(join(privateRoot,'tasks.sqlite'));
 t.after(async()=>{ledger.close();await rm(privateRoot,{recursive:true,force:true});await rm(workspace,{recursive:true,force:true});});
 const identity={tenant:'community',account:'device-local',loginSession:'fixture',device:'local-desktop'};
 const task={...identity,run:randomUUID(),messageId:randomUUID(),employee:randomUUID(),conversation:randomUUID(),fence:1,expiresAt:Date.now()+60000,source:'desktop',message:'generate',model:'gpt-6-astra'};
 ledger.accept(task,identity);
 const artifacts=new ArtifactStore(join(privateRoot,'artifacts'));
 const tool=imageTools({privateRoot,brokerPort:31999,artifacts,ledger,generate:async()=>png})[0];
 const run={task,config:{workspace},artifacts:[]};
 const result=await tool.call(run,{prompt:'fixture',path:'slides/01-slide.png',size:'1536x864'},new AbortController().signal);
 assert.equal(result.size,'1x1');assert.equal(result.requested_size,'1536x864');
 assert.deepEqual(await readFile(join(workspace,'slides/01-slide.png')),png);
 assert.equal(run.artifacts.length,1);assert.equal(run.deliverables[0].name,'slides/01-slide.png');
 assert.deepEqual((await artifacts.read({tenant:task.tenant,account:task.account,device:task.device,employee:task.employee,conversation:task.conversation,run:task.run},result.artifact.local_artifact)).bytes,png);
 const page=await tool.call(run,{prompt:'slide',path:'slides/02.png',slide_asset:true},new AbortController().signal);
 assert.equal(page.artifact,undefined);
 assert.deepEqual(await readFile(join(workspace,page.path)),png);
 assert.equal(run.artifacts.length,1);
 assert.equal(run.deliverables.length,1);
});
