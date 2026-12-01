import { createRequire } from 'node:module';
import { existsSync, readFileSync } from 'node:fs';
import { cp, mkdir, mkdtemp, realpath, rename, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { createServer } from 'node:http';
import { createHash, randomUUID } from 'node:crypto';
import { historyRows } from './history.js';
import { deliveryReplyGuide, presentationGuide } from './reply-guide.js';
import { skillRuntime } from './skill-runtime.js';
import { dirname, join, resolve } from 'node:path';
import type { DesktopTurn, DesktopEngine } from './engine.js';
import type { TurnOutcome } from '../pool/process-pool.js';
import type { ZapFrame } from '../translate/sse.js';
import { assertTask, LocalError, type LocalTask } from './ledger.js';
import { desktopEnvironment } from './platform.js';
import { confineDesktop } from './confinement.js';
import { PartialStopError, runOwnedCommand } from './process.js';
import { systemInfo } from './system.js';

export function codexSessionKey(turn: DesktopTurn): string {
  const first = historyRows(turn.history).find(row => row['role'] === 'user');
  // Pipe helpers and credentials rotate per turn; neither defines a conversation.
  // version 2: persona moved from baseInstructions to developerInstructions; do not resume v1 threads.
  // version 5: native workspace execution with writable conversation skill copies.
  // Version 6 keeps previous briefs out of the current user message.
  return createHash('sha256').update(JSON.stringify({ version: 6, tenant: turn.task.tenant,
    account: turn.task.account, device: turn.task.device, conversation: turn.task.conversation,
    workspace: turn.workspace, model: turn.task.model, protocol: turn.protocol,
    persona: turn.persona, skills: turn.skillsDir,
    anchor: first?.['text'] ?? first?.['content'] ?? turn.prompt ?? turn.task.message,
  })).digest('hex');
}

export const CODEX_VERSION = '0.172.0';

export function codexTarget(platform: NodeJS.Platform, arch: string): string | undefined {
  if (platform === 'darwin') return arch === 'arm64' ? 'aarch64-apple-darwin' : arch === 'x64' ? 'x86_64-apple-darwin' : undefined;
  return platform === 'win32' && arch === 'x64' ? 'x86_64-pc-windows-msvc' : undefined;
}

/** Never use PATH/global CLI. Availability also requires the real startup/transport probe. */
export function bundledCodex(packageRoot: string): string | undefined {
  const target = codexTarget(process.platform, process.arch);
  if (!target) return undefined;
  try {
    const require = createRequire(join(packageRoot, 'package.json'));
    const pkg = require.resolve('@openai/codex/package.json');
    if (JSON.parse(readFileSync(pkg, 'utf8')).version !== CODEX_VERSION) return undefined;
    if (process.platform === 'win32') {
      const root = resolve(packageRoot, 'native/codex');
      const binary = join(root, 'codex.exe');
      const build = JSON.parse(readFileSync(join(root, 'build.json'), 'utf8'));
      if (build.version !== CODEX_VERSION || build.variant !== 'zhiban-appcontainer-1' ||
          build.source_sha256 !== '8a4a4bd174f87394ed7a63c8fe1bf8207d9d691468e465fe56e418018ecc5549' ||
          createHash('sha256').update(readFileSync(binary)).digest('hex') !== build.binary_sha256) return undefined;
      return binary;
    }
    let root = dirname(pkg);
    try { root = dirname(require.resolve(`@openai/codex-${process.platform}-${process.arch}/package.json`)); } catch { /* older bundled layout */ }
    const binary = join(root, 'vendor', target, 'bin', 'codex');
    return existsSync(binary) ? binary : undefined;
  } catch { return undefined; }
}

/** Startup probe has no account, model request, user configuration or tools. */
export async function probeCodex(packageRoot: string): Promise<boolean> {
  const binary = bundledCodex(packageRoot);
  if (!binary) return false;
  const root = await realpath(await mkdtemp(join(tmpdir(), 'zhiban-codex-probe-')));
  let cleanupSafe = true;
  const nonce = randomUUID();
  const broker = createServer((req, res) => { res.end(req.url === `/${nonce}` ? nonce : 'invalid'); });
  try {
    await new Promise<void>(resolve => broker.listen(0, '127.0.0.1', resolve));
    const port = (broker.address() as { port: number }).port;
    const argv = confineDesktop([process.execPath, resolve(packageRoot, 'assets/bridge/codex-probe.mjs'), binary, `http://127.0.0.1:${port}`, nonce], {readOnly:[resolve(packageRoot,process.platform === 'win32' ? 'node_modules/ws' : 'node_modules'),resolve(packageRoot,'assets')],readWrite:[root],brokerPort:port});
    const result = await runOwnedCommand(argv,{cwd:root,env:{...desktopEnvironment(root),CODEX_HOME:root},signal:AbortSignal.timeout(process.platform === 'win32' ? 30_000 : process.arch === 'x64' ? 60_000 : 10_000),maxOutputBytes:4096});
    return result.code===0 && result.stdout==='ok';
  } catch (error) {
    if (error instanceof PartialStopError) cleanupSafe = false;
    return false;
  } finally {
    broker.closeAllConnections(); broker.close();
    if (cleanupSafe) await rm(root,{recursive:true,force:true,maxRetries:3,retryDelay:100}).catch(() => {});
  }
}

export class CodexDesktopEngine {
  private readonly active = new Map<string, { controller: AbortController; done: Promise<TurnOutcome> }>();
  constructor(private readonly opts: { packageRoot: string; cacheRoot: string; brokerURL: string }) {}

  run(turn: DesktopTurn): Promise<TurnOutcome> {
    assertTask(turn.task);
    if (this.active.has(turn.task.run)) throw new LocalError('local.run_conflict');
    const controller = new AbortController();
    const done = this.execute({ ...turn, signal: AbortSignal.any([turn.signal, controller.signal]) }).finally(() => this.active.delete(turn.task.run));
    this.active.set(turn.task.run, { controller, done });
    return done;
  }

  private async execute(turn: DesktopTurn): Promise<TurnOutcome> {
    const binary = bundledCodex(this.opts.packageRoot);
    if (!binary) throw new LocalError('local.engine_unavailable');
    if (turn.protocol !== 'openai-compatible') throw new LocalError('local.model_protocol_mismatch');
    const url = new URL(this.opts.brokerURL);
    if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1' || !url.port || url.pathname !== '/') throw new LocalError('local.invalid_broker_url');
    await mkdir(this.opts.cacheRoot, { recursive: true, mode: 0o700 });
    const sessionRoot = join(this.opts.cacheRoot, codexSessionKey(turn));
    await mkdir(sessionRoot, { recursive: true, mode: 0o700 });
    const root = await realpath(sessionRoot);
    const workspace = await realpath(turn.workspace);
    const full = turn.mode === 'full';
    const home = join(root, 'home');
    // Some skills install dependencies beside their own scripts. Use a private,
    // writable conversation copy so their normal workflow cannot alter the shared package.
    const skills = turn.skillsDir ? join(root, 'skills') : undefined;
    const runtime = skillRuntime(this.opts.packageRoot);
    const driver = resolve(this.opts.packageRoot, 'assets/bridge/codex-app-server.mjs');
    const controller = new AbortController();
    const signal = AbortSignal.any([turn.signal, controller.signal]);
    let pending = '', terminal = false;
    // Retain Codex's own agent loop, tools and base instructions. The selected skill owns its workflow.
    const instructions = `${turn.persona}
当前请求以本轮用户消息为准。直接回应问候和问题；仅在用户要求续作或引用旧内容时使用会话上下文，必要时用 read_conversation_history 读取原会话。技能与文件交付规则只在本轮请求相关时适用。当前宿主选择的模型标识为 ${JSON.stringify(turn.task.model)}。
${deliveryReplyGuide}
本机事实：${JSON.stringify(systemInfo())}。当前工作目录为 ${workspace}，${process.platform === 'win32' ? '读取附件优先使用 office_read；精确统计 Excel 时通过 local_shell 运行随包 Python/openpyxl。在工作目录执行命令时传 workspace_runtime，按实际依赖选 system、python 或 bundled。' : '原生命令、文件读取和补丁工具可直接在此执行，优先使用它们完成技能脚本、依赖检查、文件编辑和图片查看。'}工作目录外的访问仍受授权范围限制。
按所选技能的完整工作流程执行，包括必要的方案、确认和审阅；用户明确授权代选时按技能处理。需要等待用户时可以直接提问并结束本轮，也可用本地 request_user_input 登记多个独立问题。无需为了结束准备阶段而声明尚未生成的成品。
依赖缺失时先检查现有环境；权限允许时可在工作目录创建虚拟环境、安装依赖或编写辅助脚本。所选技能位于本会话独立副本，可按技能脚本在副本中安装依赖，共享技能原件保持不变。预览和渲染失败时读取具体错误并修复，不能跳过验收声称成功。
最终需要显示为附件的文件，检查后调用 publish_artifact（工作目录相对路径和 MIME）即可，无需先 declare_deliverables。资料、分析、脚本等内部文件不作为成品附件；用户或技能明确要求交付的源文件除外。只报告实际完成的结果。${turn.presentationSkill ? '\n' + presentationGuide : ''}`;
    const prompt = turn.prompt ?? turn.task.message;
    try {
      await mkdir(home, { recursive: true });
      if (skills && !existsSync(skills)) {
        const stage = join(root, '.skills-' + randomUUID());
        try { await cp(turn.skillsDir!, stage, { recursive: true }); await rename(stage, skills); }
        finally { await rm(stage, { recursive: true, force: true }); }
      }
      await cp(resolve(this.opts.packageRoot, 'assets/desktop-skills'), join(home, 'skills'), { recursive: true });
      const command = [process.execPath, driver];
      // Codex applies its own read-only/on-request or confirmed full-access policy.
      // A second macOS sandbox prevents Codex from applying its native sandbox
      // (sandbox_apply EPERM), and breaks package managers and plugin discovery.
      // Windows still needs the existing Job/AppContainer transport adapter.
      const argv = process.platform === 'darwin' ? command : confineDesktop(command, {
        readOnly: [resolve(this.opts.packageRoot, process.platform === 'win32' ? 'node_modules/ws' : 'node_modules'), resolve(this.opts.packageRoot, 'assets'), ...runtime.readOnly, ...(turn.skillsDir ? [turn.skillsDir] : [])],
        readWrite: [root, workspace], network: full, localPreview: full, skillBrowser: runtime.browser, brokerPort: Number(url.port), limits: { cpuSeconds: 900, maxRssMb: 2048, maxProcesses: 64 },
      });
      const result = await runOwnedCommand(argv, {
        cwd: workspace, env: { ...runtime.environment(desktopEnvironment(home)), CODEX_HOME: home, NODE_PATH: resolve(this.opts.packageRoot, 'node_modules'), LOCAL_AGENT_BROKER_URL: url.origin, LOCAL_AGENT_BROKER_KEY: turn.credential },
        signal, timeoutMs: Math.max(1, Math.min(60 * 60_000, turn.task.expiresAt-Date.now())), maxOutputBytes: 16_000_000,
        limits: { cpuSeconds: 900, maxRssMb: 2048, maxProcesses: 64, intervalMs: 1000 },
        input: JSON.stringify({ binary, cwd: workspace, mode: turn.mode ?? 'assist', statePath: join(root, 'thread.json'), messageId: turn.task.messageId, model: turn.task.model, effort: /^gpt-6(?:[.-]|$)/.test(turn.task.model) ? 'high' : undefined, instructions, prompt, skillsDir: skills }),
        onStdout: (chunk) => {
          pending += chunk;
          if (pending.length > 4_000_000) throw new LocalError('local.invalid_engine_event');
          for (;;) {
            const end = pending.indexOf('\n'); if (end < 0) break;
            const line = pending.slice(0,end); pending=pending.slice(end+1); if (!line) continue;
            const wire = JSON.parse(line) as {event:string;data:Record<string,unknown>};
            if (wire.event === 'local.usage' && wire.data?.['message_id'] === turn.task.messageId) { turn.onUsage?.(wire.data['usage'] as Record<string, unknown>); continue; }
            const frame = wire as ZapFrame;
            if (frame.data?.['message_id'] !== turn.task.messageId || !['message.block.delta','message.reasoning','message.tool_call','message.tool_result','message.completed','message.failed','message.cancelled'].includes(frame.event)) throw new LocalError('local.invalid_engine_event');
            if (terminal) throw new LocalError('local.engine_already_completed');
            terminal = ['message.completed','message.failed','message.cancelled'].includes(frame.event);
            turn.onFrame?.(frame);
          }
        },
      });
      if (!terminal || result.code !== 0) return { kind: 'died', detail: 'local.codex_execution_failed' };
      return { kind: 'completed', turn: undefined };
    } finally { controller.abort(); /* Keep only this conversation's isolated Codex state for resume. */ }
  }

  async cancel(task: LocalTask): Promise<void> { const run=this.active.get(task.run); if (run) { run.controller.abort(); await run.done.catch(() => {}); } }
  async stop(): Promise<void> { for (const run of this.active.values()) run.controller.abort(); await Promise.allSettled([...this.active.values()].map(run=>run.done)); }
}

/** One device/supervisor, selected engine per immutable task. */
export class LocalEngineRouter {
  constructor(private readonly dsh: DesktopEngine, private readonly codex: CodexDesktopEngine) {}
  run(turn: DesktopTurn): Promise<TurnOutcome> {
    if (turn.task.engine === 'codex_app_server') return this.codex.run(turn);
    if (turn.task.engine && turn.task.engine !== 'dsh') throw new LocalError('local.engine_unavailable');
    return this.dsh.run(turn);
  }
  cancel(task: LocalTask): Promise<void> { return task.engine === 'codex_app_server' ? this.codex.cancel(task) : this.dsh.cancel(task); }
  async stop(): Promise<void> { await Promise.all([this.dsh.stop(),this.codex.stop()]); }
}
