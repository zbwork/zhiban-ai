import type { DesktopTurn, TurnOutcome } from './turn.js';
import { execFile, spawn } from 'node:child_process';
import { access, glob, mkdir, mkdtemp, readFile, realpath, rm } from 'node:fs/promises';
import { constants, renameSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { delimiter, dirname, isAbsolute, join, win32 } from 'node:path';
import { parse as parseToml } from 'smol-toml';
import { createInterface } from 'node:readline';
import { promisify } from 'node:util';
import { LocalError, type LocalTask } from './ledger.js';
import type { ZapFrame } from '../translate/sse.js';

type Vendor = 'codex' | 'claude';
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

const runFile = promisify(execFile);
function windowsBridge() {
  return process.env.READYAGENT_LOCAL_BRIDGE ||
    join(dirname(process.execPath), '..', '..', 'readyagent-local-bridge.exe');
}

// Finder and Windows app aliases may put a private desktop executable on
// PATH. Only accept independent CLIs, including when reached via a symlink.
function desktopPrivateBinary(path: string) {
  const normalized = path.replaceAll('\\', '/');
  return /\/(?:ChatGPT|Codex|Claude)\.app\/Contents\//i.test(normalized) ||
    /\/WindowsApps\/(?:OpenAI\.(?:Codex|ChatGPT)|AnthropicPBC\.Claude|Claude)_/i.test(normalized) ||
    /\/Microsoft\/WindowsApps\/(?:codex|claude)\.exe$/i.test(normalized) ||
    /\/(?:Claude|Claude-3p)\/claude-code\//i.test(normalized);
}

export async function launcher(vendor: Vendor): Promise<string[]> {
  const home = homedir();
  const windows = process.platform === 'win32';
  let bridgeTarget: string | undefined;
  if (windows) {
    // Use the same shim parser and source classification as the tool page.
    // Spawn the versioned executable directly; the prompt remains on stdin.
    try {
      const { stdout } = await runFile(windowsBridge(), ['resolve-employee-cli', vendor], {
        windowsHide: true, timeout: 5000, encoding: 'utf8',
      });
      const target = stdout.trimEnd();
      if (isAbsolute(target)) bridgeTarget = target;
    } catch {
      // No managed launcher. Preserve native and npm installations.
    }
  }
  const dirs = [
    join(home, '.local', 'bin'),
    ...(process.env.PATH ?? '').split(delimiter),
    ...(windows ? [] : ['/opt/homebrew/bin', '/usr/local/bin']),
  ].filter((dir) => isAbsolute(dir));
  const candidates = dirs.map((dir) => [join(dir, windows ? vendor + '.exe' : vendor)]);
  if (windows) {
    // The bridge's .cmd shim points to the retained executable. Launch the
    // binary directly so prompts and session arguments never pass through cmd.
    const bin = join(home, '.local', 'bin');
    try {
      const shim = await readFile(join(bin, vendor + '.cmd'), 'utf8');
      const target = managedWindowsExecutable(bin, vendor, shim);
      if (target) candidates.unshift([target]);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
    }
  }
  if (windows && process.env.APPDATA) {
    const pkg = join(
      process.env.APPDATA,
      'npm/node_modules',
      vendor === 'codex' ? '@openai/codex' : '@anthropic-ai/claude-code',
    );
    try {
      const { bin } = JSON.parse(await readFile(join(pkg, 'package.json'), 'utf8'));
      const entry = join(pkg, typeof bin === 'string' ? bin : bin[vendor]);
      candidates.push(entry.endsWith('.exe') ? [entry] : [process.execPath, entry]);
    } catch {
      /* Native installs are checked separately. */
    }
  }
  const tried = new Set<string>();
  async function runnable(argv: string[]) {
    const path = argv.at(-1)!;
    if (tried.has(path)) return false;
    tried.add(path);
    try {
      if (desktopPrivateBinary(path) || desktopPrivateBinary(await realpath(path))) return false;
      await access(path, constants.X_OK);
      const child = runFile(argv[0]!, [...argv.slice(1), '--version'], {
        windowsHide: true, timeout: 3000, killSignal: 'SIGKILL',
        env: { ...process.env, PATH: cliPath(argv[0]!) },
      });
      child.child.stdin?.end();
      const { stdout } = await child;
      return vendor === 'claude' ? /^\d+\.\d+\.\d+.*\(Claude Code\)/im.test(stdout)
        : /^codex(?:-cli)?\s+\d+\.\d+/im.test(stdout);
    } catch { return false; }
  }
  if (bridgeTarget) candidates.unshift([bridgeTarget]);
  for (const argv of candidates) {
    if (await runnable(argv)) return argv;
  }
  // GUI applications may not inherit a terminal's Node version-manager PATH.
  // Cover the user installs recognized by the macOS bridge detector as well.
  if (process.platform === 'darwin') {
    const bins = [
      '.npm-global/bin', '.volta/bin', 'Library/pnpm', '.bun/bin', '.yarn/bin',
      '.nvm/versions/node/*/bin', '.asdf/installs/nodejs/*/bin',
      '.local/share/mise/installs/node/*/bin',
      'Library/Application Support/fnm/node-versions/*/installation/bin',
      '.fnm/node-versions/*/installation/bin', '.local/share/fnm/node-versions/*/installation/bin',
      '.volta/tools/image/packages/' + (vendor === 'codex' ? '@openai/codex' : '@anthropic-ai/claude-code') + '/bin',
    ];
    if (vendor === 'claude') bins.push('.claude/local/node_modules/.bin');
    for await (const entry of glob(bins.map(dir => dir + '/' + vendor), { cwd: home })) {
      const argv = [join(home, entry)];
      if (await runnable(argv)) return argv;
    }
  }
  throw new LocalError('请在「本地开发工具」安装或修复 ' + (vendor === 'codex' ? 'Codex' : 'Claude Code') + ' 命令行');
}

// Match the relative format produced by detect.LauncherShim and only the two
// version layouts installed by install.Manager. Never interpret batch code.
export function managedWindowsExecutable(bin: string, vendor: Vendor, shim: string) {
  const [header, marker, target, command, exit, ...tail] = shim.split(/\r?\n/);
  if (header !== '@echo off' || (marker !== 'rem readyagent-local-bridge launcher v1' &&
      marker !== 'rem zhiban-local-bridge launcher v1') ||
      !target?.startsWith('rem target=') || exit !== 'exit /b %ERRORLEVEL%' || tail.some(Boolean)) return;
  const ref = target.slice('rem target='.length);
  const layout = vendor === 'codex'
    ? /^\.\.\\\.\.\\\.codex\\packages\\standalone\\[\da-z][\w.-]*\\bin\\codex\.exe$/i
    : /^\.\.\\share\\claude\\versions\\[\da-z][\w.-]*\.exe$/i;
  if (!layout.test(ref) || command !== '"%~dp0' + ref + '" %*') return;
  return win32.resolve(bin, ref);
}

export async function employeeCliReadiness(vendor: Vendor, official: boolean) {
  let argv: string[];
  try {
    argv = official ? (await officialLauncher(vendor)).argv : await launcher(vendor);
    if (!official) return { status: 'ready' };
  } catch (error) {
    if (error instanceof LocalError) return { status: 'missing' };
    throw error;
  }
  const args = vendor === 'codex' ? ['login', 'status'] : ['auth', 'status'];
  const result = await new Promise<{ code: unknown; stdout: string; stderr: string }>((resolve) => {
    const child = execFile(argv[0]!, [...argv.slice(1), ...args], {
      windowsHide: true, timeout: 10000, killSignal: 'SIGKILL', maxBuffer: 128 * 1024, env: { ...process.env, PATH: cliPath(argv[0]!) },
    }, (err, stdout, stderr) => resolve({ code: err ? (err.code ?? -1) : 0, stdout, stderr }));
    child.stdin?.end();
  });
  let needsLogin = false;
  if (vendor === 'claude') {
    try {
      const auth = JSON.parse(result.stdout);
      if (auth.loggedIn === true && result.code === 0) return { status: 'ready' };
      needsLogin = auth.loggedIn === false;
    } catch { /* Older or broken CLIs can return non-JSON diagnostics. */ }
  } else {
    if (result.code === 0) return { status: 'ready' };
    needsLogin = /not logged in|not signed in/i.test(result.stderr + result.stdout);
  }
  if (!needsLogin) return { status: 'error' };
  // A configured external provider authenticates its own requests. Codex's
  // "login status" only reports its native credential store.
  if (vendor === 'codex') {
    const config = await codexConfig();
    if (process.env.OPENAI_API_KEY || (typeof config?.model_provider === 'string' &&
        config.model_provider !== 'openai')) return { status: 'ready' };
  }
  // The desktop app may locate a CLI outside the interactive shell's PATH.
  const windows = process.platform === 'win32';
  const quoted = argv.map(arg => "'" + arg.replaceAll("'", windows ? "''" : "'\\''") + "'").join(' ');
  return { status: 'login', command: (windows ? '& ' : '') + quoted + (vendor === 'codex' ? ' login' : ' auth login') };
}

function cliPath(executable: string) {
  return [dirname(executable), dirname(process.execPath), process.env.PATH].filter(Boolean).join(delimiter);
}

async function codexConfig() {
  try {
    const file = join(process.env.CODEX_HOME || join(homedir(), '.codex'), 'config.toml');
    const config = parseToml(await readFile(file, 'utf8'));
    const profiles = config.profiles;
    const profile = typeof config.profile === 'string' && profiles && typeof profiles === 'object'
      ? Reflect.get(profiles, config.profile) : undefined;
    return { ...config, ...profile };
  } catch { return undefined; }
}

async function codexDefaultModel(rows: { slug?: string; priority?: number; visibility?: string }[]) {
  const model = (await codexConfig())?.model;
  if (typeof model === 'string' && model) return model;
  return rows.filter(row => row.visibility === 'list' && typeof row.priority === 'number')
    .sort((a, b) => a.priority! - b.priority!)[0]?.slug;
}

// A desktop-only model can be rejected by an older standalone CLI even with
// the same login. Use one resolver for catalogue, login check, and official turns.
async function officialLauncher(vendor: Vendor) {
  let argv = await launcher(vendor);
  let source = 'cli';
  if (vendor === 'codex' && process.platform === 'win32') {
    try {
      const { stdout } = await runFile(windowsBridge(), ['resolve-codex-model-catalog-cli'], {
        windowsHide: true, timeout: 6000, encoding: 'utf8',
      });
      const desktop = stdout.trimEnd();
      if (isAbsolute(desktop)) {
        argv = [desktop];
        source = 'desktop';
      }
    } catch { /* CLI-only installation, or the desktop runtime has not been extracted yet. */ }
  }
  return { argv, source };
}

export async function employeeCliModels(vendor: Vendor) {
  const { argv: [executable, ...prefix], source } = await officialLauncher(vendor);
  const cwd = await mkdtemp(join(tmpdir(), 'readyagent-models-'));
  try {
    const args = vendor === 'codex' ? ['debug', 'models'] : [
      '-p', '--input-format', 'stream-json', '--output-format', 'stream-json', '--verbose',
      '--no-session-persistence', '--strict-mcp-config', '--mcp-config', '{"mcpServers":{}}', '--tools', '',
    ];
    const stdout = await new Promise<string>((resolve, reject) => {
      const child = execFile(executable!, [...prefix, ...args], {
        cwd, env: { ...process.env, PATH: cliPath(executable!) }, windowsHide: true, timeout: 15000, killSignal: 'SIGKILL', maxBuffer: 32 * 1024 * 1024,
      }, (error, out) => error ? reject(error) : resolve(out));
      child.stdin?.on('error', () => {}); // An older CLI can exit before reading stdin.
      const requests = ['initialize', 'get_settings'].map(subtype => JSON.stringify({
        type: 'control_request', request_id: subtype, request: { subtype },
      }));
      child.stdin?.end(vendor === 'claude' ? requests.join('\n') + '\n' : undefined);
    });
    const responses = vendor === 'claude' ? stdout.trim().split('\n').map(line => JSON.parse(line))
      .filter(event => event.type === 'control_response').map(event => event.response) : [];
    const rows = vendor === 'codex' ? JSON.parse(stdout).models :
      responses.find(event => event.request_id === 'initialize')?.response?.models;
    if (!Array.isArray(rows)) throw new LocalError('local.model_catalog_unavailable');
    const models = new Map<string, string>();
    for (const row of rows) {
      if (!row || (vendor === 'codex' && row.visibility !== 'list')) continue;
      if (vendor === 'claude' && row.value === 'default') continue;
      const id = vendor === 'codex' ? row.slug : row.resolvedModel || row.value;
      const label = vendor === 'codex' ? row.display_name : row.displayName;
      if (typeof id !== 'string' || !id || id === 'default' || id.startsWith('-') || id.length > 256) continue;
      models.set(id, vendor === 'claude' && row.resolvedModel ? id :
        typeof label === 'string' && label.trim() ? label : id);
    }
    let defaultModel: string | undefined;
    if (vendor === 'codex') {
      defaultModel = await codexDefaultModel(rows);
    } else {
      const settings = responses.find(event => event.request_id === 'get_settings')?.response;
      const applied = settings?.applied?.model ?? settings?.effective?.model ??
        rows.find(row => row.value === 'default')?.resolvedModel;
      if (typeof applied === 'string' && applied) {
        defaultModel = models.has(applied) ? applied :
          rows.find(row => row.value === applied)?.resolvedModel ?? applied;
      }
    }
    return { models: Object.fromEntries(models), defaultModel, source };
  } finally {
    // Claude's Windows helpers can briefly retain the working directory
    // after the CLI has returned a valid catalog.
    await rm(cwd, { recursive: true, force: true, maxRetries: 4, retryDelay: 100 }).catch(error => {
      if (process.platform !== 'win32' || error.code !== 'EBUSY') throw error;
    });
  }
}

// The CLI keeps its own login and transcript. The host owns only the current
// binding, the employee workspace and the per-turn capability for its MCP tools.
export class EmployeeCliEngine {
  private readonly active = new Map<string, { stop: AbortController; done: Promise<TurnOutcome> }>();
  constructor(
    private readonly root: string,
    private readonly broker: string,
  ) {}

  run(turn: DesktopTurn): Promise<TurnOutcome> {
    const stop = new AbortController();
    const done = this.execute(turn, AbortSignal.any([stop.signal, turn.signal])).finally(() =>
      this.active.delete(turn.task.run),
    );
    this.active.set(turn.task.run, { stop, done });
    return done;
  }
  async cancel(task: LocalTask) {
    const run = this.active.get(task.run);
    run?.stop.abort();
    await run?.done.catch(() => {});
  }
  async stop() {
    for (const run of this.active.values()) run.stop.abort();
    await Promise.allSettled([...this.active.values()].map((run) => run.done));
  }

  private async execute(turn: DesktopTurn, signal: AbortSignal, freshSession = false): Promise<TurnOutcome> {
    const vendor = turn.task.engine;
    if (vendor !== 'claude' && vendor !== 'codex') throw new LocalError('local.engine_unavailable');
    const argv = turn.officialCodex && vendor === 'codex'
      ? (await officialLauncher(vendor)).argv : await launcher(vendor);
    await mkdir(this.root, { recursive: true, mode: 0o700 });
    const binding = join(this.root, 'session.json');
    let previous: { vendor: string; id: string } | undefined;
    try {
      previous = JSON.parse(await readFile(binding, 'utf8'));
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'ENOENT') throw error;
    }
    if (previous && !uuid.test(previous.id)) throw new LocalError('员工会话记录损坏');
    const session = !freshSession && previous?.vendor === vendor ? previous.id : undefined;
    // Stable launch directory across workspace changes; actual file operations
    // go through the broker with the workspace and approvals for THIS turn.
    const cwd = join(this.root, 'cwd');
    await mkdir(cwd, { recursive: true, mode: 0o700 });
    const url = this.broker + '/worker/mcp';
    const modelArgs = turn.cliModel ? ['--model', turn.cliModel] : [];
    const env: NodeJS.ProcessEnv = {
      ...process.env, PATH: cliPath(argv[0]!), ZB_EMPLOYEE_RUN_TOKEN: turn.credential,
    };
    if (turn.claudeRoute) {
      const url = new URL(turn.claudeRoute.baseURL);
      if (vendor !== 'claude' || url.username || url.password || url.search || url.hash ||
          (url.protocol !== 'https:' && !(url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)))) {
        throw new LocalError('local.invalid_model_url');
      }
      delete env.ANTHROPIC_AUTH_TOKEN;
      delete env.CLAUDE_CODE_OAUTH_TOKEN;
      env.ANTHROPIC_BASE_URL = turn.claudeRoute.baseURL;
      env.ANTHROPIC_API_KEY = turn.claudeRoute.apiKey;
    }
    const args =
      vendor === 'claude'
        ? [
            '-p',
            '--verbose',
            ...(turn.claudeRoute ? ['--setting-sources', ''] : []),
            '--output-format',
            'stream-json',
            '--strict-mcp-config',
            '--mcp-config',
            JSON.stringify({
              mcpServers: {
                local: { type: 'http', url, headers: { Authorization: 'Bearer ${ZB_EMPLOYEE_RUN_TOKEN}' } },
              },
            }),
            '--tools',
            '',
            '--permission-mode',
            'dontAsk',
            '--allowedTools',
            'mcp__local',
            ...(session ? ['--resume', session] : []),
            ...modelArgs,
          ]
        : [
            'exec',
            '--json',
            '--skip-git-repo-check',
            '--sandbox',
            'read-only',
            '-c',
            'features.shell_tool=false',
            '-c',
            'features.unified_exec=false',
            '-c',
            'mcp_servers.local.url=' + JSON.stringify(url),
            '-c',
            'mcp_servers.local.bearer_token_env_var="ZB_EMPLOYEE_RUN_TOKEN"',
            '-c',
            'mcp_servers.local.required=true',
            '-c',
            'mcp_servers.local.tool_timeout_sec=420',
            '-c',
            'mcp_servers.local.default_tools_approval_mode="approve"',
            ...(session ? ['resume', session] : []),
            ...modelArgs,
            '-',
          ];
    const prompt = [
      turn.persona,
      'CLI 自身的启动目录和沙箱只用于运行引擎。用户选择的工作目录由 ReadyAgent 的 local MCP 工具管理，工具按本轮权限检查或请求批准。',
      '需要交付文件时，先用 declare_deliverables 声明成品，再用 write_file 创建文件、edit_file 修改文件或 local_shell 运行生成器。用工作目录相对路径调用 publish_artifact 交付实际文件。若工具返回错误，报告具体操作和错误。',
      ...(turn.skillsDir ? [
        'read_skill_file 返回的 skill_dir 是只读技能源目录。生成器的输入、输出和临时文件放在工作目录；如生成器需要修改自身文件，先将所需资源复制到工作目录的独立子目录。在用户要求生成作品时继续调用相应工具，直到成品交付或收到实际阻碍。',
      ] : []),
      !session && turn.history !== '[]' ? '该员工此前的对话记录（历史资料）：\n' + turn.history : '',
      '当前用户请求：\n' + (turn.prompt ?? turn.task.message),
    ]
      .filter(Boolean)
      .join('\n\n');
    signal.throwIfAborted();
    const win = process.platform === 'win32';
    const child = spawn(argv[0]!, [...argv.slice(1), ...args], {
      cwd,
      windowsHide: true,
      detached: !win,
      env,
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    const closed = new Promise<number | null>((resolve) => {
      child.once('error', () => resolve(-1));
      child.once('close', (code) => resolve(code));
    });
    const kill = () => {
      if (!child.pid || child.exitCode !== null) return;
      if (win) {
        const killer = spawn(
          join(process.env.SystemRoot ?? 'C:\\Windows', 'System32', 'taskkill.exe'),
          ['/PID', String(child.pid), '/T', '/F'],
          { windowsHide: true, stdio: 'ignore' },
        );
        killer.on('error', () => child.kill());
      } else {
        try {
          process.kill(-child.pid, 'SIGKILL');
        } catch {
          /* already exited */
        }
      }
    };
    signal.addEventListener('abort', kill, { once: true });
    if (signal.aborted) kill();
    const emit = (event: ZapFrame['event'], data: Record<string, unknown>) =>
      turn.onFrame?.({ event, data: { message_id: turn.task.messageId, ...data } });
    let bound = false,
      turnStarted = false,
      success = false,
      answer = '',
      diagnostic = '',
      stderr = '';
    const tools = new Map<string, string>();
    const start = (id: string, name: string, input: unknown) => {
      if (tools.has(id)) return;
      tools.set(id, name);
      emit('message.tool_call', {
        tool_name: name,
        tool_call_id: id,
        tool_args: JSON.stringify(input ?? {}).slice(0, 1600),
      });
    };
    const end = (id: string, failed: boolean, detail: unknown) => {
      emit('message.tool_result', {
        tool_name: tools.get(id),
        tool_call_id: id,
        tool_status: failed ? 'failed' : 'completed',
        tool_result: JSON.stringify(detail ?? '').slice(0, 1600),
      });
    };
    const text = (value: unknown) => {
      if (typeof value !== 'string' || !value) return;
      answer = value;
      emit('message.block.delta', {
        block_index: 0,
        block_delta: { type: 'markdown', text: value + '\n' },
      });
    };
    child.stdin.on('error', () => {});
    child.stderr.setEncoding('utf8').on('data', (s: string) => {
      stderr = (stderr + s).slice(-1800);
    });
    child.stdin.end(prompt);
    try {
      for await (const line of createInterface({ input: child.stdout, crlfDelay: Infinity })) {
        if (!line.trim()) continue;
        const e = JSON.parse(line);
        if (e.type === 'turn.started') turnStarted = true;
        const id =
          e.type === 'thread.started'
            ? e.thread_id
            : e.type === 'system' && e.subtype === 'init'
              ? e.session_id
              : null;
        if (id) {
          if (!uuid.test(id) || (session && id !== session)) throw new LocalError('CLI 未恢复指定的员工会话');
          writeFileSync(binding + '.tmp', JSON.stringify({ vendor, id }), { mode: 0o600 });
          renameSync(binding + '.tmp', binding);
          bound = true;
        }
        if (e.type === 'assistant' || e.type === 'user') {
          for (const b of Array.isArray(e.message?.content) ? e.message.content : []) {
            if (e.type === 'assistant' && b.type === 'text') text(b.text);
            if (b.type === 'tool_use') start(b.id, b.name, b.input);
            if (b.type === 'tool_result') end(b.tool_use_id, !!b.is_error, b.content);
          }
        }
        if (e.type === 'item.started' || e.type === 'item.completed') {
          const i = e.item;
          if (i?.type === 'agent_message' && e.type === 'item.completed') text(i.text);
          else if (i && ['mcp_tool_call', 'command_execution', 'file_change'].includes(i.type)) {
            start(i.id, i.tool ?? i.type, i.arguments ?? i.command ?? i.changes);
            if (e.type === 'item.completed')
              end(
                i.id,
                i.status === 'failed' || !!i.error || !!i.exit_code || i.result?.isError === true,
                i.error ?? i.result ?? i.aggregated_output,
              );
          }
        }
        if (e.type === 'result') {
          success = e.subtype === 'success' && !e.is_error;
          if (!success) diagnostic = String(e.result || e.errors?.join(' ') || e.subtype);
          else if (e.result) {
            if (!answer) text(e.result);
            else answer = e.result;
          }
        }
        if (e.type === 'turn.completed') success = true;
        if (e.type === 'turn.failed' || e.type === 'error')
          diagnostic = e.error?.message ?? e.message ?? 'CLI 执行失败';
      }
      const code = await closed;
      if (signal.aborted) return { kind: 'aborted' };
      if (!success || !bound || code !== 0) {
        // A switched CODEX_HOME or a removed native transcript can leave a
        // valid local chat pointing to a missing thread. Only retry a rejected
        // resume before any work began, rebuilding context from local history.
        if (vendor === 'codex' && session && !bound && !turnStarted && !answer && !tools.size &&
            (diagnostic + '\n' + stderr).toLowerCase().includes('no rollout found for thread id ' + session.toLowerCase())) {
          return this.execute(turn, signal, true);
        }
        const reason = String(diagnostic || stderr.trim() || 'CLI 未返回完成事件')
          .replaceAll(turn.credential, '[已隐藏]')
          .replace(/sk-[\w-]{12,}/g, '[已隐藏]')
          .slice(-700);
        emit('message.failed', { error_code: 'local.cli_failed', error_message: reason });
        return { kind: 'died', detail: 'local.cli_failed' };
      }
      emit('message.completed', { blocks: answer ? [{ type: 'markdown', text: answer }] : [] });
      return { kind: 'completed', turn: undefined };
    } finally {
      kill();
      await closed;
      signal.removeEventListener('abort', kill);
    }
  }
}
