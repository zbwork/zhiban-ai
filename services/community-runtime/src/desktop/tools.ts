import { presentationCheckpointReply } from './reply-guide.js';
import { desktopEnvironment, desktopShell, persistenceDenyPaths } from './platform.js';
import { declareDeliverables, deliveryDeclaration, existingDeliveryIssues, inspectArtifact, writtenDeliveryIssues } from './deliverables.js';
import { homedir } from 'node:os';
import { delimiter, isAbsolute, join, relative, sep } from 'node:path';
import { mkdir, open, realpath } from 'node:fs/promises';
import { existsSync, constants } from 'node:fs';
import { z } from 'zod';
import { type ArtifactStore, type ArtifactOwner, validateRelativePath } from './artifacts.js';
import type { DesktopTool } from './broker.js';
import { confineDesktop } from './confinement.js';
import { CommandTimeoutError, PartialStopError, runOwnedCommand } from './process.js';
import type { ActiveLocalRun } from './supervisor.js';
import { LocalError } from './ledger.js';
import { writeWorkspaceBytes } from './workspace-files.js';
import { ensureComponent, shellComponents, componentStaging } from './optional-runtime.js';
import { skillRuntime } from './skill-runtime.js';
import { pptxQualityFeedback } from './deck-quality.js';

export interface LocalToolOptions { privateRoot: string; artifacts: ArtifactStore; brokerPort: number; runtimeReadRoots?: string[]; moduleRoot?: string; bundledSkillsRoot?: string; packageRoot?: string }

// Include snapshot validation and registration in the lock, including Office's publisher.
const publications = new WeakMap<ActiveLocalRun, Promise<unknown>>();
async function publishSerially<T>(run: ActiveLocalRun, publish: () => Promise<T>): Promise<T> {
  const pending = (publications.get(run) ?? Promise.resolve()).catch(() => {}).then(publish);
  publications.set(run, pending);
  try { return await pending; } finally { if (publications.get(run) === pending) publications.delete(run); }
}

/** File operations execute inside the same OS boundary as shell, preventing symlink-race escapes from host I/O. */
export function localTools(opts: LocalToolOptions): DesktopTool[] {
  const windows = process.platform === 'win32';
  const shellEnvironment = z.enum(['system', 'python', 'bundled']);
  const schemaFor = (schema: z.ZodType) => z.toJSONSchema(schema) as Record<string, unknown>;
  const file = z.object({ path: z.string().min(1).max(2048) }).strict();
  const skillFile = z.object({ skill_code: z.string().regex(/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/), path: z.string().min(1).max(2048).default('SKILL.md') }).strict();
  const confirmationQuestion = z.object({ question: z.string().trim().min(1).max(4000), options: z.array(z.string().trim().min(1).max(500)).max(6).default([]) }).strict();
  // MCP requires an object at the schema root.
  const confirmation = z.object({
    reason: z.enum(['missing_required_input', 'explicit_user_review', 'other_task']).optional(),
    questions: z.array(confirmationQuestion).min(1).max(8).optional(),
    question: confirmationQuestion.shape.question.optional(), options: confirmationQuestion.shape.options.removeDefault().optional(),
  }).strict().refine(input => input.questions !== undefined
    ? input.question === undefined && input.options === undefined : input.question !== undefined,
  { message: 'Provide questions, or a single question/options pair, exclusively.' });
  const write = file.extend({ text: z.string().max(2_000_000) });
  const edit = write.extend({ expected_sha256: z.string().regex(/^[0-9a-f]{64}$/) });
  /** A successful write stays successful; declared wording gaps are reported while they can still be fixed. */
  function withDraftFeedback(run: ActiveLocalRun, args: Record<string, unknown>, result: unknown) {
    const delivery_issues = writtenDeliveryIssues(run, String(args['path']), String(args['text']));
    return delivery_issues.length ? { ...(result as Record<string, unknown>), delivery_issues,
      next_step: '文件已写入，但正文缺少本轮声明的 text_contains 短语。请补回这些原样短语，或在措辞确有调整时重新 declare_deliverables 更新完整清单；不要删除用户要求的内容。' } : result;
  }
  async function execute(run: ActiveLocalRun, script: string, args: Record<string, unknown>, signal: AbortSignal, writable: boolean) {
    const workspace = await realpath(run.config.workspace);
    const errorCodes: Record<string, string> = { ENOENT: 'local.file_missing', ENOTDIR: 'local.file_not_directory', EISDIR: 'local.file_not_regular', EACCES: 'local.file_access_denied', EPERM: 'local.file_access_denied', EEXIST: 'local.file_exists', FILE_LIMIT: 'local.file_size_limit', FILE_CHANGED: 'local.file_changed' };
    // Static child scripts return only an allowlisted code, never raw stderr/paths.
    const guarded = `try { ${script} } catch (error) { const allowed = ${JSON.stringify(Object.keys(errorCodes))}; process.stdout.write(JSON.stringify({local_file_error: allowed.includes(error.code) ? error.code : 'UNKNOWN'})); process.exitCode = 1; }`;
    const argv = confineDesktop([process.execPath, '-e', guarded], {
      // These fixed scripts use only Node built-ins. On Windows, granting the
      // dependency tree propagates ACLs through every package on each file call.
      readOnly: [workspace, ...(process.platform === 'win32' ? [] : opts.runtimeReadRoots ?? [])], readWrite: writable ? [workspace] : [], brokerPort: opts.brokerPort,
      deny: [opts.privateRoot],
    });
    const result = await runOwnedCommand(argv, { cwd: workspace, env: desktopEnvironment(workspace), signal, input: JSON.stringify(args) });
    if (result.code !== 0) {
      let code = 'local.file_operation_failed';
      try { code = errorCodes[(JSON.parse(result.stdout) as { local_file_error: string }).local_file_error] ?? code; } catch { /* Keep unknown process failures generic. */ }
      throw new LocalError(code);
    }
    return JSON.parse(result.stdout) as unknown;
  }
  // All interpolated code below is static; caller parameters travel as a separate argv value.
  const prelude = "const fs=require('node:fs'); const crypto=require('node:crypto'); const path=require('node:path'); const a=JSON.parse(process.argv[1]??fs.readFileSync(0,'utf8')); const out=v=>process.stdout.write(JSON.stringify(v));";
  return [
    {
      name: 'request_user_input', description: '需要真实用户输入时调用。制作 PPT 时常规偏好和阶段审阅由你自行决定；确缺必需资料用 reason=missing_required_input，用户明确要求先看稿用 explicit_user_review，非 PPT 任务用 other_task。多个独立问题使用 questions 数组，每项包含 question 和 options（推荐项在前）；不能把不同问题的答案捆绑为套餐。单个问题也兼容 question/options。用户已经指定的页数、受众等是约束，不要在其他选项中擅自改动。调用后简短提示并结束本轮，等待用户下一条消息；这不是用户批准，不得自行视为确认。仅暂停最终产物的缺失检查，已发布文件仍会校验。后续恢复制作时重新声明完整交付清单。', operation: 'read',
      schema: confirmation, inputSchema: schemaFor(confirmation),
      call: async (run, args, signal) => {
        signal.throwIfAborted();
        const input = confirmation.parse(args);
        if (run.config?.presentationSkill && !input.reason) {
          return { status: 'continue_generation', instruction: presentationCheckpointReply };
        }
        run.awaitingUserInput = { questions: input.questions ?? [{ question: input.question!, options: input.options ?? [] }] };
        return { status: 'awaiting_user_input', ...run.awaitingUserInput };
      },
    },
    {
      name: 'declare_deliverables', description: '发布成品前声明用户要求的完整交付清单。内部 source.md、analysis.md、脚本等准备文件可直接写入，不需要声明或发布；只有用户或技能明确要求作为交付物时才列入。name 填文件名；同名文件分布在不同子目录（如 design-demos/dir-1/index.html）时填工作目录内相对路径，发布时 path 与之一致。后一次非空清单替换旧清单，修正另存时更新完整清单，仍列出用户要求的全部结果。纯问答无需调用，已有非空清单不能改为空。Office/生图工具自动发布，不必重复 publish_artifact；其他文件完成后再发布。text_contains 是必须实际写入可读正文的内容要求，只选用户原文中的关键事实短语，不填可能改写的设计措辞；HTML 按页面可见文字比对、忽略空格。后续改写正文时保留这些短语或同步更新声明；已有文件不满足时返回 delivery_issues，先修正再结束，不用于排版或公式验收。', operation: 'read',
      schema: deliveryDeclaration, inputSchema: schemaFor(deliveryDeclaration),
      call: async (run, args, signal) => {
        signal.throwIfAborted();
        declareDeliverables(run, deliveryDeclaration.parse(args).files);
        const delivery_issues = await existingDeliveryIssues(run, opts.artifacts);
        return { files: run.deliverables, delivery_issues, ...(delivery_issues.length ? { next_step: '已有文件未满足清单要求，请补齐 missing_text 或大小要求后另存新版本，并更新完整交付清单；不要降低要求或直接结束。' } : {}) };
      },
      isError: result => Array.isArray((result as Record<string, unknown>)['delivery_issues']) && ((result as Record<string, unknown>)['delivery_issues'] as unknown[]).length > 0,
    },
    {
      name: 'read_skill_file', description: '读取本轮已加载关联技能及内置 office-local、visual-materials 的 SKILL.md 或参考文本，最多 256 KB。skill_code 使用可用关联技能清单中的 code 或上述内置 code；path 为包内相对路径，默认 SKILL.md。无需切换工作目录，不使用市场 code 猜原生 skill 名称。', operation: 'read',
      schema: skillFile, inputSchema: schemaFor(skillFile),
      call: async (run, args, signal) => {
        signal.throwIfAborted();
        const input = skillFile.parse(args);
        // Built-ins are host-owned and explicitly allowlisted, never caller paths.
        const base = opts.bundledSkillsRoot && ['office-local', 'visual-materials'].includes(input.skill_code)
          ? opts.bundledSkillsRoot : run.config.skillsDir;
        if (!base) throw new LocalError('local.skill_unavailable');
        validateRelativePath(input.skill_code); validateRelativePath(input.path);
        const root = await realpath(join(base, input.skill_code)).catch((error: NodeJS.ErrnoException) => {
          if (error.code === 'ENOENT') throw new LocalError('local.skill_unavailable');
          throw error;
        });
        validateRelativePath(relative(await realpath(base), root).split(sep).join('/'));
        const source = await realpath(join(root, input.path)).catch((error: NodeJS.ErrnoException) => {
          if (error.code === 'ENOENT' || error.code === 'ENOTDIR') throw new LocalError('local.skill_file_missing');
          throw error;
        });
        validateRelativePath(relative(root, source).split(sep).join('/'));
        const fd = await open(source, constants.O_RDONLY | constants.O_NOFOLLOW);
        try {
          const st = await fd.stat();
          if (!st.isFile() || st.nlink !== 1 || st.size > 256000) throw new LocalError('local.file_size_limit');
          const bytes = await fd.readFile();
          signal.throwIfAborted();
          if (bytes.length !== st.size) throw new LocalError('local.file_changed');
          return { skill_code: input.skill_code, skill_dir: root, absolute_path: source, path: input.path, text: bytes.toString('utf8') };
        } finally { await fd.close(); }
      },
    },
    {
      name: 'copy_skill_file', description: '把已加载技能包中的脚本或模板复制到工作目录后使用。目标必须是新文件；执行脚本另经 local_shell 审批。', operation: 'write',
      schema: z.object({ skill_code: z.string().regex(/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/), path: z.string().min(1).max(2048), destination: z.string().min(1).max(2048) }).strict(),
      inputSchema: { type: 'object', properties: { skill_code: { type: 'string' }, path: { type: 'string' }, destination: { type: 'string' } }, required: ['skill_code', 'path', 'destination'] },
      call: async (run, args, signal) => {
        if (!run.config.skillsDir) throw new LocalError('local.skill_unavailable');
        validateRelativePath(String(args['path'])); validateRelativePath(String(args['skill_code']));
        // This tree is created by the host ZIP extractor; workers only have a read-only grant.
        const fd = await open(join(run.config.skillsDir, String(args['skill_code']), String(args['path'])), constants.O_RDONLY | constants.O_NOFOLLOW);
        try {
          const st = await fd.stat();
          if (!st.isFile() || st.size > 16 * 1024 * 1024) throw new LocalError('local.file_size_limit');
          const bytes = await fd.readFile();
          if (bytes.length !== st.size) throw new LocalError('local.file_changed');
          await writeWorkspaceBytes(run.config.workspace, String(args['destination']), bytes, opts, signal);
          return { path: args['destination'], size: bytes.length };
        } finally { await fd.close(); }
      },
    },
    {
      name: 'read_file', description: '读取已授权工作目录内的文本文件，最多 256 KB；返回内容及 SHA-256。', operation: 'read', schema: file, inputSchema: schemaFor(file),
      call: async (run, args, signal) => {
        validateRelativePath(String(args['path']));
        return execute(run, prelude + `const fd=fs.openSync(a.path,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW); try { const st=fs.fstatSync(fd); if(!st.isFile()||st.nlink!==1) throw Object.assign(Error(),{code:'EISDIR'}); if(st.size>256000) throw Object.assign(Error(),{code:'FILE_LIMIT'}); const b=Buffer.alloc(st.size+1); const n=fs.readSync(fd,b,0,b.length,0); if(n!==st.size) throw Object.assign(Error(),{code:'FILE_CHANGED'}); const bytes=b.subarray(0,n); out({text:bytes.toString('utf8'),sha256:crypto.createHash('sha256').update(bytes).digest('hex')}); } finally{fs.closeSync(fd);}`, args, signal, false);
      },
    },
    {
      name: 'list_files', description: '列出授权工作目录的一个子目录。空路径表示当前工作目录，不跟随符号链接。', operation: 'read', schema: z.object({ path: z.string().max(2048).default('') }).strict(),
      inputSchema: { type: 'object', properties: { path: { type: 'string' } } },
      call: async (run, args, signal) => {
        if (args['path']) validateRelativePath(String(args['path']));
        return execute(run, prelude + "const entries=fs.readdirSync(a.path||'.',{withFileTypes:true}); out({entries:entries.slice(0,500).map(e=>({name:e.name,type:e.isSymbolicLink()?'link':e.isDirectory()?'directory':'file'})),truncated:entries.length>500});", args, signal, false);
      },
    },
    {
      name: 'write_file', description: '在工作目录创建新文本文件，拒绝覆盖已有文件；修改已有文件使用 edit_file。', operation: 'write', schema: write, inputSchema: schemaFor(write),
      call: async (run, args, signal) => {
        validateRelativePath(String(args['path']));
        return withDraftFeedback(run, args, await execute(run, prelude + "fs.mkdirSync(path.dirname(a.path),{recursive:true}); fs.writeFileSync(a.path,a.text,{flag:'wx'}); out({ok:true,path:a.path});", args, signal, true));
      },
    },
    {
      name: 'edit_file', description: '按读取时的 SHA-256 修改已有文本文件；内容已变化则拒绝覆盖。ask/assist 需要批准。', operation: 'overwrite', schema: edit, inputSchema: schemaFor(edit),
      call: async (run, args, signal) => {
        validateRelativePath(String(args['path']));
        return withDraftFeedback(run, args, await execute(run, prelude + "const fd=fs.openSync(a.path,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW); let old; try{const st=fs.fstatSync(fd);if(!st.isFile()||st.nlink!==1||st.size>2000000)throw Error('limit');old=fs.readFileSync(fd);}finally{fs.closeSync(fd);} if(crypto.createHash('sha256').update(old).digest('hex')!==a.expected_sha256)throw Error('conflict'); const temp=a.path+'.'+crypto.randomUUID()+'.tmp'; fs.writeFileSync(temp,a.text,{flag:'wx'}); try{if(crypto.createHash('sha256').update(fs.readFileSync(a.path)).digest('hex')!==a.expected_sha256)throw Error('conflict');fs.renameSync(temp,a.path);out({ok:true,path:a.path});}finally{try{fs.unlinkSync(temp);}catch{}}", args, signal, true));
      },
    },
    {
      name: 'local_shell', description: '脚本需要 Python 或 Chromium 时用 skill_components 指定 python 或 browser；首次使用自动下载。在已授权工作目录执行命令；可用 node 执行代码，并通过 require 加载随包 docx、exceljs、pptxgenjs、officeparser 库处理或修改文件。ask/assist 逐次批准且禁止直接联网与工作目录外访问；full 按本机确认范围执行。' + (windows ? ' 在工作目录执行时请传 workspace_runtime：普通 PowerShell/cmd 选 system，Python 脚本或 Excel 统计选 python，Node 或混合工具选 bundled。完整访问模式下需要用户主目录时省略此参数。' : ''), operation: 'shell',
      isError: (result) => (result as { code: number }).code !== 0,
      schema: z.object({ command: z.string().min(1).max(32_000), skill_components: z.array(z.enum(['python', 'browser'])).max(2).optional(), timeout_ms: z.number().int().min(100).max(300_000).optional(), ...(windows ? { workspace_runtime: shellEnvironment.optional() } : {}) }).strict(),
      inputSchema: { type: 'object', properties: { command: { type: 'string' }, skill_components: {type: 'array', items: {type: 'string', enum: ['python','browser']}, maxItems: 2}, timeout_ms: { type: 'integer', minimum: 100, maximum: 300000 }, ...(windows ? { workspace_runtime: { type: 'string', enum: shellEnvironment.options } } : {}) }, required: ['command'] },
      call: async (run, args, signal) => {
        const workspace = await realpath(run.config.workspace);
        const full = run.policy.mode === 'full';
        const command = String(args['command']);
        // Legacy callers omit workspace_runtime. Only infer a smaller sandbox for literal
        // workspace listings and echo probes. Arbitrary scripts retain their existing scope.
        const simple = /^(?:cmd(?:\.exe)? \/c echo [\w -]+|(?:dir|Get-ChildItem)(?: [\w-]+)?)$/i.test(command.trim());
        const scope = windows ? args['workspace_runtime'] ?? (simple ? 'system' : undefined) : undefined;
        const timeoutMs = Number(args['timeout_ms'] ?? (scope === 'bundled' ? 180_000 : 60_000));
        const requested = shellComponents(command, (args['skill_components'] as string[] | undefined) ?? [], scope === 'python');
        if (opts.packageRoot) {
          for (const component of requested) await ensureComponent(component, signal);
        }
        const standalone = (scope === 'system' && !requested.length) || (scope === 'python' && !requested.includes('browser'));
        const home = full ? await realpath(homedir()) : undefined;
        const roots = home && !scope ? [workspace, home] : [workspace];
        const runtime = opts.packageRoot ? skillRuntime(opts.packageRoot) : undefined;
        // Full widens reads/writes to the home directory, but never to paths that would outlive the
        // session that granted it (Q1: denied outright, no per-task approval path).
        const dependencies = standalone ? (scope === 'python' && runtime?.pythonRoot ? [runtime.pythonRoot] : [])
          : [...(opts.runtimeReadRoots ?? []), ...(runtime?.readOnly ?? [])];
        const protectedPaths = home ? persistenceDenyPaths(home).filter(path => {
          if (!scope || existsSync(path)) return true;
          const child = relative(workspace, path);
          return !isAbsolute(child) && child !== '..' && !child.startsWith('..' + sep);
        }) : [];
        // AppContainer needs an existing object to deny outside the writable
        // workspace. On first use no optional component has created it yet.
        if (windows && home) await mkdir(componentStaging, { recursive: true, mode: 0o700 });
        const argv = confineDesktop(desktopShell(command), {
          windowsStandaloneShell: standalone,
          readOnly: [...dependencies, ...(run.config.skillsDir ? [run.config.skillsDir] : []), ...(opts.bundledSkillsRoot ? [opts.bundledSkillsRoot] : [])], readWrite: roots,
          brokerPort: opts.brokerPort, network: full, localPreview: full, skillBrowser: runtime?.browser === true,
          deny: [opts.privateRoot, ...(existsSync(componentStaging) || home ? [componentStaging] : []), ...protectedPaths],
        });
        try {
          const base = { ...desktopEnvironment(workspace), ...(opts.moduleRoot ? { NODE_PATH: opts.moduleRoot } : {}) };
          const env: NodeJS.ProcessEnv = standalone ? desktopEnvironment(workspace) : runtime ? runtime.environment(base) : base;
          if (full) {
            for (const [i, file] of (run.config.attachments ?? []).entries()) {
              env['READYAGENT_ATTACHMENT_' + (i + 1)] = file.path;
            }
          }
          if (scope === 'python' && runtime?.pythonRoot) {
            env.PATH = runtime.pythonRoot + delimiter + env.PATH;
            env.PYTHONNOUSERSITE = '1';
            env.PYTHONDONTWRITEBYTECODE = '1';
          }
          return await runOwnedCommand(argv, { cwd: workspace, env, timeoutMs, signal });
        } catch (err) {
          // Unreaped descendants are recorded on the run so settling can lock this workspace (Q5).
          if (err instanceof PartialStopError) run.stopResidual = (run.stopResidual ?? 0) + err.residual;
          if (err instanceof CommandTimeoutError) return {
            ...err.output, error: err.code, timeout_ms: err.timeoutMs,
            message: '命令超过执行时限，进程已停止。stdout/stderr 是停止前的输出，不代表任务成功；检查最后完成的步骤和已有文件，不要原样反复重试。',
          };
          throw err;
        }
      },
    },
    {
      name: 'publish_artifact', description: '发布已完成的结果文件：保留本机文件卡片，并按当前运行配置归档。仅发布需交付的结果，不发布临时文件。返回 delivery_issues 时，文件快照已保留但不满足声明要求，须修正 missing_text 或大小问题并重新发布后再结束。PPTX 另返回 quality_issues 自动质检（文字与底色对比不足、小于 14pt 的文字、原始资料中没有的数字），据此修正后重新发布；确属误报可说明理由。', operation: 'read',
      schema: file.extend({ mime: z.string().regex(/^[a-z0-9.+-]+\/[a-z0-9.+-]+$/i) }),
      inputSchema: { type: 'object', properties: { path: { type: 'string' }, mime: { type: 'string' } }, required: ['path', 'mime'] },
      call: (run, args, signal) => publishSerially(run, async () => {
        signal.throwIfAborted();
        const owner: ArtifactOwner = { tenant: run.task.tenant, account: run.task.account, device: run.task.device, employee: run.task.employee, conversation: run.task.conversation, run: run.task.run };
        const artifact = await opts.artifacts.publish(owner, run.config.workspace, String(args['path']), String(args['mime']), async (path, limit) => {
          // Host never opens the user-controlled source file: OS confinement seals parent-directory races.
          const workspace = await realpath(run.config.workspace);
          const script = prelude + `const fd=fs.openSync(a.path,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW);try{const st=fs.fstatSync(fd);if(!st.isFile()||st.nlink!==1||st.size>a.limit)throw Error('limit');const b=Buffer.alloc(st.size+1);let n=0;while(n<b.length){const r=fs.readSync(fd,b,n,b.length-n,n);if(!r)break;n+=r;}const end=fs.fstatSync(fd);if(n!==st.size||end.size!==st.size||end.mtimeMs!==st.mtimeMs||end.ctimeMs!==st.ctimeMs)throw Error('changed');process.stdout.write(b.subarray(0,n).toString('base64'));}finally{fs.closeSync(fd);}`;
          const argv = confineDesktop([process.execPath, '-e', script, JSON.stringify({ path, limit })], { readOnly: [workspace], readWrite: [], brokerPort: opts.brokerPort, deny: [opts.privateRoot] });
          const captured = await runOwnedCommand(argv, { cwd: workspace, env: desktopEnvironment(workspace), signal, maxOutputBytes: Math.ceil(limit / 3) * 4 + 4096 });
          if (captured.code !== 0) throw new LocalError('local.file_refused');
          return Buffer.from(captured.stdout, 'base64');
        }, run.artifacts);
        const snapshot = await opts.artifacts.read(owner, artifact.local_artifact);
        try { inspectArtifact(artifact, snapshot.bytes); } catch { throw new LocalError('local.deliverable_invalid'); }
        if (!run.artifacts.some(item => item.local_artifact.artifact_id === artifact.local_artifact.artifact_id)) {
          run.artifacts.push(artifact);
          run.artifactsChanged?.();
        }
        signal.throwIfAborted();
        const delivery_issues = await existingDeliveryIssues(run, opts.artifacts, { name: artifact.name, path: String(args['path']) });
        // Quality feedback never makes publication an error: identical retries would trip the repeated-failure stop.
        return { ...artifact, delivery_issues, ...pptxQualityFeedback(run, artifact.name, snapshot.bytes), ...(delivery_issues.length ? {
          next_step: '文件快照已保留，但未满足本轮声明。请根据 missing_text 和大小要求修正实际内容，重新发布；不要降低要求或直接结束。',
        } : {}) };
      }),
      isError: result => ((result as { delivery_issues: unknown[] }).delivery_issues).length > 0,
    },
  ];
}
