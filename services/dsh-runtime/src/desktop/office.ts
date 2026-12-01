import { desktopEnvironment } from './platform.js';
import { declareDeliverables, existingDeliveryIssues } from './deliverables.js';
import { pptxQualityFeedback } from './deck-quality.js';
import { basename, dirname, extname, join, posix } from 'node:path';
import { existsSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { mkdtemp, realpath, rm } from 'node:fs/promises';
import { z } from 'zod';
import type { DesktopTool } from './broker.js';
import type { ActiveLocalRun } from './supervisor.js';
import { officeCreate, officeCreateInput, officeRead } from './office-schema.js';
import { confineDesktop } from './confinement.js';
import { fingerprint, LocalError } from './ledger.js';
import type { ArtifactMeta, ArtifactOwner } from './artifacts.js';
import { runOwnedCommand } from './process.js';
import { localTools, type LocalToolOptions } from './tools.js';

import { withOfficeConversion } from './office-render.js';
import { officeRenderer } from './office-renderer.js';

const legacyFormats = new Map<string, 'docx' | 'pptx' | 'xlsx'>([['.doc', 'docx'], ['.ppt', 'pptx'], ['.xls', 'xlsx']]);
const mime = { docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation' };

// Granting AppContainer access to the entire bundled npm tree rewrites ACLs
// on tens of thousands of unrelated files for every read. Follow npm's locked
// dependency tree and grant only the installed parser packages for this format.
function windowsReadDependencies(root: string, packages: string[]): string[] {
  type Package = { dependencies?: Record<string, string>; optionalDependencies?: Record<string, string> };
  const lock: { packages: Record<string, Package> } = JSON.parse(readFileSync(join(root, 'package-lock.json'), 'utf8'));
  const visited = new Set<string>();
  function visit(path: string) {
    if (visited.has(path)) return;
    visited.add(path);
    const entry = lock.packages[path];
    if (!entry) throw new LocalError('local.office_operation_failed');
    for (const name of Object.keys({ ...entry.dependencies, ...entry.optionalDependencies })) {
      let parent = path;
      while (true) {
        const child = posix.join(parent, 'node_modules', name);
        if (lock.packages[child] && existsSync(join(root, child))) { visit(child); break; }
        if (!parent) break;
        parent = parent.slice(0, parent.lastIndexOf('node_modules/')).replace(/\/$/, '');
      }
    }
  }
  for (const name of packages) visit('node_modules/' + name);
  // Nested dependencies already inherit access from the enclosing package.
  return [...visited].filter(path => !path.includes('/node_modules/')).map(path => join(root, path));
}

export function officeTools(opts: LocalToolOptions & { packageRoot: string }): DesktopTool[] {
  const creations = new WeakMap<ActiveLocalRun, Map<string, Promise<Record<string, unknown>>>>();
  const invoke = async (run: ActiveLocalRun, operation: 'read' | 'create', args: Record<string, unknown>, signal: AbortSignal, directory = run.config.workspace) => {
    const workspace = await realpath(directory);
    const ext = extname(String(args['path'])).toLowerCase();
    const legacy = operation === 'read' && ['.doc', '.xls', '.ppt'].includes(ext);
    const scratch = legacy ? await mkdtemp(join(await realpath(tmpdir()), 'zhiban-office-')) : undefined;
    try {
      const input = JSON.stringify({ operation, args, scratch });
      if (input.length > 4 * 1024 * 1024) throw new LocalError('local.office_input_limit');
      const dependencies = operation === 'read' && process.platform === 'win32'
        ? windowsReadDependencies(opts.packageRoot, ['zod', ...(['.txt', '.md', '.markdown'].includes(ext) ? [] : ext === '.pdf' ? ['pdfjs-dist'] : ['officeparser']), ...(legacy ? ['@deepseek-ai/libreoffice-kit'] : [])])
        : [join(opts.packageRoot, 'node_modules')];
      const argv = confineDesktop([process.execPath, '--max-old-space-size=256', join(opts.packageRoot, 'dist/desktop/office-worker.js')], {
        // The bundled LibreOffice WASM instance exceeds the standard 1 GiB
        // job limit during initialization, even for a small legacy document.
        limits: legacy && process.platform === 'win32' ? { maxRssMb: 2048, maxProcesses: 32, cpuSeconds: 120 } : undefined,
        directoryMetadata: operation === 'read' && process.platform === 'win32' ? [join(opts.packageRoot, 'node_modules'), ...dependencies.map(path => dirname(path))] : [],
        readOnly: [workspace, join(opts.packageRoot, 'dist'), ...dependencies], readWrite: scratch ? [scratch] : operation === 'create' ? [workspace] : [], brokerPort: opts.brokerPort, deny: [opts.privateRoot],
      });
      // On Windows the deadline includes AppContainer ACL setup and cleanup
      // across the parser's dependencies, not just document parsing.
      const timeoutMs = operation === 'read' && process.platform === 'win32' ? 180000 : legacy ? 120000 : 60000;
      const env = desktopEnvironment(scratch ?? workspace);
      if (legacy && process.platform === 'win32') {
        // The converter starts a Node Worker with empty execArgv. Give it the
        // same confined path resolver as the main worker.
        const preload = join(opts.packageRoot, 'assets/bridge/windows-broker.cjs').replaceAll('\\', '/');
        env['NODE_OPTIONS'] = '--preserve-symlinks --preserve-symlinks-main --require ' + JSON.stringify(preload);
      }
      const result = await runOwnedCommand(argv, { cwd: workspace, env, signal, input, timeoutMs, maxOutputBytes: 256000 });
      if (result.code !== 0) {
        const safe = result.stderr.trim().split('\n').at(-1) ?? '';
        throw new LocalError(['local.office_file_exists', 'local.office_file_missing', 'local.office_access_denied', 'local.office_invalid_format'].includes(safe) ? safe : 'local.office_operation_failed');
      }
      return JSON.parse(result.stdout) as Record<string, unknown>;
    } finally {
      if (scratch) await rm(scratch, { recursive: true, force: true, maxRetries: 3 });
    }
  };
  const publish = localTools(opts).find((tool) => tool.name === 'publish_artifact')!;
  const feedback = async (run: ActiveLocalRun, result: Record<string, unknown>, path: string) => {
    const artifact = result['artifact'] as ArtifactMeta;
    const delivery_issues = await existingDeliveryIssues(run, opts.artifacts, { name: artifact.name, path });
    const owner: ArtifactOwner = { tenant: run.task.tenant, account: run.task.account, device: run.task.device, employee: run.task.employee, conversation: run.task.conversation, run: run.task.run };
    const quality = pptxQualityFeedback(run, artifact.name, (await opts.artifacts.read(owner, artifact.local_artifact)).bytes);
    return { ...result, delivery_issues, ...quality, next_step: delivery_issues.length
      ? '文件已创建，但缺少声明的内容或大小要求。请补齐 missing_text 后另存新版本，并更新完整交付清单；不要降低要求或直接结束。'
      : '文件已创建、基本结构检查通过并已发布。无需重复创建或读取相同内容；若已满足用户要求，请直接给出简短交付回复。结构检查不等同于视觉排版验收。' };
  };
  return [
    { name: 'office_read', description: '读取工作目录内 Word（doc/docx）、Excel（xls/xlsx）、PPT（ppt/pptx）、PDF、RTF/ODF、Markdown 和 TXT 的正文及表格。支持 offset 分页；不执行宏，不包含扫描件 OCR。', operation: 'read', schema: officeRead, inputSchema: z.toJSONSchema(officeRead) as Record<string, unknown>, call: async (run, args, signal) => {
        const path = String(args['path']);
        const ext = extname(path).toLowerCase();
        const modern = legacyFormats.get(ext);
        if (modern && process.platform === 'darwin' && officeRenderer()) {
          return withOfficeConversion(run.config.workspace, path, modern, opts, signal, async (dir, name) => ({
            ...await invoke(run, 'read', { ...args, path: name }, signal, dir), format: ext.slice(1),
          }));
        }
        return invoke(run, 'read', args, signal);
      } },
    { name: 'office_create', description: '生成并交付可编辑 Word/Excel/PPT 文件，不能传空参数。Word 必传 kind="docx", path="报告.docx", title="报告", paragraphs=["正文段落"]；Excel 传 kind="xlsx", path, sheets；PPT 传 kind="pptx", path, title, slides。图片版 slides 按页序传 [{image_path:"pages/01.png"}, ...]，每页只放这一张完整图片，直接组装并发布。请求批准模式由宿主等待用户批准后写入。拒绝覆盖已有文件；表格不声称执行了公式。', operation: 'write', schema: officeCreate, inputSchema: z.toJSONSchema(officeCreateInput) as Record<string, unknown>,
      call: async (run, args, signal) => {
        signal.throwIfAborted();
        const cache = creations.get(run) ?? new Map<string, Promise<Record<string, unknown>>>();
        creations.set(run, cache);
        const key = fingerprint(args);
        const existing = cache.get(key);
        if (existing) {
          const result = await existing;
          const owner: ArtifactOwner = { tenant: run.task.tenant, account: run.task.account, device: run.task.device, employee: run.task.employee, conversation: run.task.conversation, run: run.task.run };
          await opts.artifacts.read(owner, (result['artifact'] as ArtifactMeta).local_artifact);
          signal.throwIfAborted();
          return feedback(run, result, String(args['path']));
        }
        const pending = (async () => {
          const result = await invoke(run, 'create', args, signal);
          const artifact = await publish.call(run, { path: args['path'], mime: mime[args['kind'] as keyof typeof mime] }, signal);
          // A failed attempt must not leave a dangling required deliverable.
          declareDeliverables(run, [...(run.deliverables ?? []), { name: basename(String(args['path'])), mime: mime[args['kind'] as keyof typeof mime], min_bytes: 1, text_contains: [] }]);
          return { ...result, artifact, structure_verified: true };
        })();
        cache.set(key, pending);
        try { return await feedback(run, await pending, String(args['path'])); } catch (error) { cache.delete(key); throw error; }
      },
      isError: result => ((result as { delivery_issues: unknown[] }).delivery_issues).length > 0,
    },
  ];
}
