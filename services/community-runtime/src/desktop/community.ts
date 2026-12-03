/** Community parent-pipe entrypoint: deliberately has no Bus/channel imports. */
import { createInterface } from 'node:readline';
import { DatabaseSync } from 'node:sqlite';
import { realpathSync } from 'node:fs';
import { setTimeout as delay } from 'node:timers/promises';
import { randomUUID } from 'node:crypto';
import { appendFile, mkdir, readdir, realpath } from 'node:fs/promises';
import { dirname, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { z } from 'zod';
import { DesktopBroker } from './broker.js';
import { EmployeeCliEngine, employeeCliModels, employeeCliReadiness } from './employee-cli.js';
import { fingerprint, LocalError, LocalLedger, type LocalTask } from './ledger.js';
import { LocalSupervisor } from './supervisor.js';
import { LocalWorkspaces } from './workspaces.js';
import { ArtifactStore } from './artifacts.js';
import { exportCommunityArtifacts } from './community-artifacts.js';
import { localTools } from './tools.js';
import { officeTools } from './office.js';
import { imageTools } from './image.js';
import { communityImageGenerator } from './community-image.js';
import { systemTool } from './system.js';
import { historyTool } from './history.js';
import { captureDeclaredDeliverables, verifyLocalDeliverables } from './deliverables.js';
import { communityComponentCheck } from './diagnostics.js';
import { importCommunityAttachments } from './community-attachments.js';
import { readModelFailure } from './model-error.js';
import { presentationSkillCodes } from './reply-guide.js';
import { materializeSkills, skillRuntime } from './skill-runtime.js';
import { visionTool } from './vision.js';
import { officeRenderTool } from './office-render.js';

const output = (value: unknown) => process.stdout.write(JSON.stringify(value) + '\n');
const modelRoute = z.object({
  baseURL: z.string().max(2048), apiKey: z.string().min(1).max(8192),
  headers: z.record(z.string(), z.string()).default({}),
  protocol: z.enum(['openai-compatible', 'anthropic-messages']),
}).strict();
type ModelRoute = z.infer<typeof modelRoute>;
export interface CommunityModelDiagnostic {
  request: string; protocol: string; attempt: number; status: number;
  code?: string; retryable: boolean; requestId?: string;
}

/** Shared by both community engines so the selected engine does not change the slide format. */
export const communityImageGuide = '仅在用户要求制作或重新生成演示时执行以下流程。用户要求阅读、总结或分析已有 PPT 时，读取原文件并回答所问。新建 PPT 默认交付图片版 PPTX。所选技能用于提炼内容、确定视觉风格和逐页提示词。用户最新要求“每页一张图片”时覆盖旧稿的可编辑要求。直接按下列流程做完，无须准备 HTML、安装技能导出器或生成多个候选模板。每页调用 image_generate，使用 ChatGPT Image（gpt-image-2）、size=1536x864、slide_asset=true 和不同的相对 PNG 路径。把该页的准确标题、正文、数字和构图写进提示词，整页含字一次成图。核对实际页图，复用已完成的正确页图。全部齐备后用 office_create(kind="pptx", path, title, slides=[{image_path:"pages/01.png"}, ...]) 按序组装，每页只有一张图片；最终只交付 PPTX。用户在当前请求明确指定可编辑文字、模板或其他格式且未改为图片版时，执行相应流程：需要可编辑文字的生图页使用无字底图叠加原生文本框。';

/** The parent chooses the destination; workers cannot redirect credentials. */
export async function communityModel(route: ModelRoute, task: LocalTask, protocol: 'chat/completions' | 'messages' | 'responses', body: Record<string, unknown>, signal: AbortSignal, diagnose?: (event: CommunityModelDiagnostic) => Promise<void>): Promise<Response> {
  const url = new URL(route.baseURL);
  if (url.username || url.password || url.search || url.hash ||
    (url.protocol !== 'https:' && !(url.protocol === 'http:' && ['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname)))) throw new LocalError('local.invalid_model_url');
  if (body['model'] !== task.model || (protocol === 'messages') !== (route.protocol === 'anthropic-messages')) throw new LocalError('local.model_protocol_mismatch');
  const base = route.baseURL.replace(/\/+$/, '');
  const apiBase = route.protocol === 'anthropic-messages' ? (base.endsWith('/v1') ? base : base + '/v1') : (url.pathname === '/' ? base + '/v1' : base);
  const headers = new Headers(route.headers);
  for (const name of ['authorization', 'x-api-key', 'host', 'cookie', 'content-length']) headers.delete(name);
  headers.set('content-type', 'application/json');
  if (route.protocol === 'anthropic-messages') { headers.set('x-api-key', route.apiKey); headers.set('anthropic-version', '2023-06-01'); }
  else headers.set('authorization', 'Bearer ' + route.apiKey);
  // Retry only an observed gateway rejection, never a delivered stream or tools.
  const serialized = JSON.stringify(body);
  const request = fingerprint(body);
  const record = async (response: Response, attempt: number, failure?: Awaited<ReturnType<typeof readModelFailure>>) => {
    const requestId = response.headers.get('x-request-id') ?? response.headers.get('request-id') ?? '';
    await diagnose?.({ request, protocol, attempt, status: response.status,
      ...(failure ? { code: failure.code } : {}), retryable: failure?.transientRequestRejection === true,
      ...(/^[a-zA-Z0-9_-]{1,128}$/.test(requestId) ? { requestId } : {}) }).catch(() => {});
  };
  const send = () => fetch(apiBase + '/' + protocol, { method: 'POST', headers, body: serialized, redirect: 'error', signal });
  let response = await send();
  if (response.ok) { await record(response, 1); return response; }
  let failure = await readModelFailure(response, signal, 'provider');
  await record(response, 1, failure);
  signal.throwIfAborted();
  if (url.origin === 'https://api.beeaicloud.com' && protocol === 'chat/completions' && failure.transientRequestRejection) {
    await delay(250, undefined, { signal });
    response = await send();
    if (response.ok) { await record(response, 2); return response; }
    failure = await readModelFailure(response, signal, 'provider');
    await record(response, 2, failure);
  }
  return new Response(JSON.stringify({ message: failure.code }), { status: response.status, headers: { 'content-type': 'application/json', 'x-local-model-upstream-status': String(response.status) } });
}

export async function runCommunity(): Promise<void> {
  if (process.stdin.isTTY) throw new LocalError('local.parent_pipe_required');
  const lines = createInterface({ input: process.stdin, crlfDelay: Infinity });
  const routes = new Map<string, ModelRoute | undefined>();
  // Only a broker tool call can request the optional route from the parent.
  const deferredRoutes = new Set<string>();
  const waiting = new Map<string, (route?: ModelRoute) => void>();
  const requests = new Map<string, Promise<ModelRoute | undefined>>();
  function toolRoute(run: string) {
    if (!deferredRoutes.has(run)) return routes.get(run);
    let request = requests.get(run);
    if (!request) {
      request = new Promise(resolve => waiting.set(run, resolve));
      requests.set(run, request);
      output({ type: 'toolRoute', id: run });
    }
    return request;
  }
  const diagnosticCounts = new Map<string, number>();
  let supervisor: LocalSupervisor | undefined;
  let broker: DesktopBroker | undefined;
  let ledger: LocalLedger | undefined;
  let employeeLock: DatabaseSync | undefined;
  let workspaces: LocalWorkspaces | undefined;
  let communityStateRoot = '';
  let toolGuide = '';
  let closing = false;
  const session = randomUUID();
  // Explicit local namespaces, never a platform identity or authorization token.
  const identity = { tenant: 'community', account: 'device-local', loginSession: session, device: 'local-desktop' };
  const shutdown = async () => {
    if (closing) return;
    closing = true;
    const deadline = setTimeout(() => process.exit(1), 8000);
    try { await supervisor?.stop(); routes.clear(); await broker?.close(); ledger?.close(); employeeLock?.close(); }
    finally { clearTimeout(deadline); process.exit(0); }
  };
  lines.once('close', () => { void shutdown(); });
  process.once('SIGTERM', () => { void shutdown(); });
  process.once('SIGINT', () => { void shutdown(); });
  // Match the desktop client's ready deadline, including cold component probes.
  const bootstrapTimeout = setTimeout(() => { void shutdown(); }, 45_000);
  let queue = Promise.resolve();
  lines.on('line', line => {
    queue = queue.then(async () => {
      let requestID: unknown;
      try {
        if (line.length > 4_000_000 || closing) throw new LocalError('local.invalid_request');
        const input = JSON.parse(line) as Record<string, unknown>;
        requestID = input['id'];
        if (!supervisor) {
          const config = z.object({ type: z.literal('initialize'), privateRoot: z.string().max(4096), documentsRoot: z.string().max(4096) }).strict().parse(input);
          if (!isAbsolute(config.privateRoot) || !isAbsolute(config.documentsRoot)) throw new LocalError('local.invalid_bootstrap');
          // The parent has connected. Windows sandbox startup can take longer
          // than the deadline for receiving the initial control message.
          clearTimeout(bootstrapTimeout);
          const components = await communityComponentCheck();
          if (!components.checks['node'] || !components.checks['isolation']) throw new LocalError('local.isolation_unavailable');
          const packageRoot = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
          await mkdir(config.privateRoot, { recursive: true, mode: 0o700 });
          const stateRoot = await realpath(config.privateRoot);
          // One helper per employee/turn. Acquire ownership before recovering its ledger:
          // a second app instance must not mark a live turn interrupted or fork a conversation.
          employeeLock = new DatabaseSync(join(stateRoot, 'employee-lock.sqlite'));
          try { employeeLock.exec('BEGIN IMMEDIATE'); }
          catch { employeeLock.close(); employeeLock = undefined; throw new LocalError('local.employee_busy'); }
          communityStateRoot = stateRoot;
          workspaces = new LocalWorkspaces({ stateRoot, documentsRoot: config.documentsRoot, identity });
          await workspaces.load();
          ledger = new LocalLedger(join(stateRoot, 'tasks.sqlite')); ledger.recover();
          const artifacts = new ArtifactStore(join(stateRoot, 'artifacts'));
          const tools = [systemTool(), historyTool()];
          broker = new DesktopBroker({
            supervisor: () => supervisor!, tools, workspaces,
            model: async (task, protocol, body, signal) => {
              const route = await toolRoute(task.run);
              signal.throwIfAborted();
              if (!route) throw new LocalError('local.model_unavailable');
              return communityModel(route, task, protocol, body, signal, async event => {
                const count = diagnosticCounts.get(task.run) ?? 0;
                if (count >= 64) return;
                diagnosticCounts.set(task.run, count + 1);
                const directory = join(stateRoot, 'model-diagnostics');
                await mkdir(directory, { recursive: true, mode: 0o700 });
                await appendFile(join(directory, task.run + '.jsonl'), JSON.stringify({ time: new Date().toISOString(), run: task.run, ...event }) + '\n', { mode: 0o600 });
              });
            },
          });
          const brokerURL = await broker.listen();
          const port = Number(new URL(brokerURL).port);
          tools.push(...localTools({ packageRoot, bundledSkillsRoot: join(packageRoot, 'assets/desktop-skills'), privateRoot: stateRoot, artifacts, brokerPort: port, runtimeReadRoots: [join(packageRoot, 'node_modules')], moduleRoot: join(packageRoot, 'node_modules') }),
            ...officeTools({ packageRoot, privateRoot: stateRoot, artifacts, brokerPort: port }));
          const generateImage = communityImageGenerator(join(stateRoot, 'image-cache'));
          tools.push(...imageTools({ privateRoot: stateRoot, artifacts, brokerPort: port, ledger,
            generate: async (task, body, signal) => {
              const route = await toolRoute(task.run);
              signal.throwIfAborted();
              if (!route) throw new LocalError('local.model_unavailable');
              return generateImage(route, body, signal);
            },
          }));
          tools.push(visionTool({ privateRoot: stateRoot, brokerPort: port }));
          tools.push(officeRenderTool({ privateRoot: stateRoot, brokerPort: port }));
          const runtimeGuide = skillRuntime(packageRoot).description;
          toolGuide = '技能通过 read_skill_file 读取，命令通过 local_shell 执行。使用真实工具结果。' + runtimeGuide;
          const engine = new EmployeeCliEngine(join(stateRoot, 'cli'), brokerURL);
          supervisor = new LocalSupervisor({ identity, ledger, engine,
            validateLease: async task => !closing && task.loginSession === session && routes.has(task.run) && task.expiresAt > Date.now(),
            requireDeliveryDeclaration: false,
            verifyDeliverables: async run => {
              if (!run.controller.signal.aborted) await captureDeclaredDeliverables(run, file => tools.find(t => t.name === 'publish_artifact')!.call(run, { path: file.name, mime: file.mime }, run.controller.signal));
              await verifyLocalDeliverables(run, artifacts);
            },
            onEvent: event => {
              output({ type: 'event', ...event });
              if (['message.completed', 'message.failed', 'message.cancelled'].includes(event.frame.event)) {
                const task = ledger!.get(event.run)!.task;
                void exportCommunityArtifacts(artifacts,
                  { tenant: task.tenant, account: task.account, conversation: task.conversation },
                  join(stateRoot, 'outputs', event.run), supervisor!.get(event.run)!.artifacts)
                  .then(files => output({ type: 'result', run: event.run, frame: event.frame, files }))
                  .catch(() => output({ type: 'result', run: event.run, frame: { event: 'message.failed', data: { error_message: '本地结果读取失败' } }, files: [] }));
                waiting.get(event.run)?.();
                waiting.delete(event.run);
                requests.delete(event.run);
                deferredRoutes.delete(event.run);
                routes.delete(event.run);
                diagnosticCounts.delete(event.run);
              }
            },
            onApproval: approval => output({ type: 'approval', ...approval }),
          });
          output({ type: 'ready', url: brokerURL, key: broker.appKey, engines: components.checks });
          return;
        }
        if (input['type'] === 'stop') { await shutdown(); return; }
        if (input['type'] === 'toolRoute') {
          const reply = z.object({type: z.literal('toolRoute'), id: z.string().uuid(), route: modelRoute.optional()}).strict().parse(input);
          waiting.get(reply.id)?.(reply.route);
          waiting.delete(reply.id);
          if (!reply.route) requests.delete(reply.id);
          return;
        }
        if (input['type'] !== 'submit') throw new LocalError('local.invalid_request');
        const request = z.object({ type: z.literal('submit'), id: z.string().uuid(), employee: z.string().uuid(), name: z.string().max(200), messageId: z.string().uuid(), engine: z.enum(['codex','claude']), workspace: z.string().max(4096).optional(), mode: z.enum(['ask', 'assist', 'full']).default('assist'), confirmation: z.string().uuid().optional(), skillsDir: z.string().max(4096).optional(), model: z.string().min(1).max(1024), officialCodex: z.boolean().optional(), cliModel: z.string().min(1).max(256).regex(/^[^-\s\x00-\x1f\x7f][^\s\x00-\x1f\x7f]*$/).optional(), claudeRoute: modelRoute.pick({ baseURL: true, apiKey: true }).optional(), attachments: z.array(z.object({ name: z.string().min(1).max(255), path: z.string().max(4096), size: z.number().int().min(0).max(10 * 1024 * 1024), sha256: z.string().regex(/^[a-f0-9]{64}$/) }).strict()).max(5).default([]), message: z.string().min(1).max(150000), persona: z.string().max(200000), history: z.string().max(500000), hasToolRoute: z.boolean().optional(), route: modelRoute.optional() }).strict().parse(input);
        const task: LocalTask = { ...identity, run: request.id, employee: request.employee, conversation: request.employee, messageId: request.messageId, engine: request.engine, model: request.model, message: request.message, fence: 1, source: 'desktop', expiresAt: Date.now() + 60 * 60_000 };
        const { selection } = await workspaces!.defaults(request.employee, request.employee, request.name);
        Object.assign(selection, await workspaces!.select({ ...selection, workspace: request.workspace ?? selection.workspace, mode: request.mode }, request.confirmation));
        let skillsDir: string | undefined;
        if (request.skillsDir) {
          const candidate = await realpath(request.skillsDir);
          // Flutter creates snapshots only below this employee's private runtime.
          const expected = join(communityStateRoot, 'skills');
          if (!isAbsolute(request.skillsDir) || candidate !== resolve(request.skillsDir) || dirname(candidate) !== expected) throw new LocalError('local.invalid_skills_path');
          skillsDir = await materializeSkills(candidate, communityStateRoot);
        }
        const presentationSkill = !!skillsDir && (await readdir(skillsDir)).some(code => presentationSkillCodes.has(code));
        const presentationRequest = presentationSkill || /ppt|powerpoint|幻灯片|演示文稿/i.test(request.message);
        const persona = [request.persona, toolGuide, ...(presentationRequest && (request.hasToolRoute || request.route?.protocol === 'openai-compatible') ? [communityImageGuide] : [])].join('\n\n');
        const attachmentGuide = await importCommunityAttachments(communityStateRoot, request.employee, selection.workspace, request.attachments);
        if (request.hasToolRoute) deferredRoutes.add(task.run);
        routes.set(task.run, request.route);
        try { await supervisor.accept(task, { ...selection, officialCodex: request.officialCodex, cliModel: request.cliModel, claudeRoute: request.claudeRoute, presentationSkill, toolGuide, persona, prompt: [request.message, attachmentGuide].filter(Boolean).join('\n\n'), history: request.history, skillsDir, protocol: request.route?.protocol ?? 'openai-compatible' }); }
        catch (error) { deferredRoutes.delete(task.run); routes.delete(task.run); throw error; }
        output({ type: 'accepted', id: request.id, workspace: selection.workspace });
      } catch (error) { output({ type: 'error', id: requestID, code: error instanceof LocalError ? error.code : 'local.request_failed' }); }
    });
  });
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const action = process.argv[2] === '--employee-models'
    ? Promise.resolve().then(() => employeeCliModels(z.enum(['codex', 'claude']).parse(process.argv[3]))).then(output)
    : process.argv[2] === '--employee-check'
      ? Promise.resolve().then(() => employeeCliReadiness(z.enum(['codex', 'claude']).parse(process.argv[3]),
          z.enum(['official', 'managed']).parse(process.argv[4]) === 'official')).then(output)
    : process.argv.includes('--self-check') ? communityComponentCheck().then(output) : runCommunity();
  void action.catch(() => { output({ type: 'error', code: 'local.helper_unavailable' }); process.exitCode = 1; });
}
