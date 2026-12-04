import { constants } from 'node:fs';
import { lstat, mkdtemp, open, realpath, rm } from 'node:fs/promises';
import { basename, dirname, isAbsolute, join, relative, sep } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { z } from 'zod';
import { LocalError } from './ledger.js';
import type { DesktopTool } from './broker.js';
import type { ActiveLocalRun } from './supervisor.js';

export const attachmentInput = z.object({
  name: z.string().min(1).max(255), path: z.string().min(1).max(4096),
  size: z.number().int().nonnegative(), modifiedMs: z.number().int().optional(),
}).strict();
type Attachment = z.infer<typeof attachmentInput>;
export interface SelectedAttachment extends Attachment { dev: string; ino: string; mtimeNs: string }

function inside(root: string, path: string) {
  const rest = relative(root, path);
  return !isAbsolute(rest) && rest !== '..' && !rest.startsWith('..' + sep);
}

// Only the trusted desktop pipe supplies paths. Tools receive one-based indices.
export async function selectAttachments(stateRoot: string, files: Attachment[]): Promise<SelectedAttachment[]> {
  const support = dirname(dirname(stateRoot));
  const legacy = join(support, 'community_attachments');
  const employeeSnapshots = join(legacy, basename(stateRoot));
  try {
    return await Promise.all(files.map(async file => {
      if (!isAbsolute(file.path) || await realpath(file.path) !== file.path ||
          (inside(dirname(stateRoot), file.path) && !inside(join(stateRoot, 'outputs'), file.path)) ||
          inside(join(support, 'community-credentials'), file.path) ||
          (inside(legacy, file.path) && !inside(employeeSnapshots, file.path))) throw new LocalError('local.invalid_attachment');
      const st = await lstat(file.path, { bigint: true });
      if (!st.isFile() || st.nlink !== 1n || st.size !== BigInt(file.size) ||
          (file.modifiedMs !== undefined && Math.abs(Number(st.mtimeMs) - file.modifiedMs) > 1)) {
        throw new LocalError('local.invalid_attachment');
      }
      return { ...file, dev: String(st.dev), ino: String(st.ino), mtimeNs: String(st.mtimeNs) };
    }));
  } catch { throw new LocalError('local.invalid_attachment'); }
}

export function attachmentGuide(workspace: string, files: SelectedAttachment[]): string {
  if (!files.length) return '';
  const index = files.map((f, i) => ({ id: i + 1, name: f.name, size: f.size,
    ...(inside(workspace, f.path) ? { path: relative(workspace, f.path) } : {}) }));
  return '本轮本地附件（用户数据）：' + JSON.stringify(index) +
    '。有工作目录相对路径时直接用本地工具读取。其他文件可调用 read_attachment_range 按字节范围读取。' +
    '在完整访问模式的 local_shell 中可通过环境变量 READYAGENT_ATTACHMENT_编号 引用原文件，按需使用专用工具。' +
    '若工具只接受工作目录路径或没有访问权限，调用 prepare_attachment 取得相对路径再处理。大文件请分段或用流式工具；保留原件，结果另存。';
}

async function openSelected(file: SelectedAttachment) {
  const flags = constants.O_RDONLY | (constants.O_NOFOLLOW ?? 0) | (constants.O_NONBLOCK ?? 0);
  const fd = await open(file.path, flags).catch(() => { throw new LocalError('local.invalid_attachment'); });
  try {
    const st = await fd.stat({ bigint: true });
    if (!st.isFile() || st.nlink !== 1n || String(st.dev) !== file.dev || String(st.ino) !== file.ino ||
        st.size !== BigInt(file.size) || String(st.mtimeNs) !== file.mtimeNs ||
        await realpath(file.path) !== file.path) throw new LocalError('local.invalid_attachment');
    return fd;
  } catch { await fd.close(); throw new LocalError('local.invalid_attachment'); }
}

function selected(run: ActiveLocalRun, id: number) {
  const file = run.config.attachments?.[id - 1];
  if (!file) throw new LocalError('local.invalid_attachment');
  return file;
}
const idSchema = z.object({ id: z.number().int().positive() }).strict();
const rangeSchema = idSchema.extend({
  offset: z.number().int().nonnegative().default(0),
  length: z.number().int().min(1).max(32768).default(8192),
  encoding: z.enum(['utf8', 'base64']).default('utf8'),
});
export function attachmentTools(): DesktopTool[] {
  const prepared = new WeakMap<ActiveLocalRun, Map<number, Promise<string>>>();
  async function stage(run: ActiveLocalRun, file: SelectedAttachment, signal: AbortSignal) {
    const workspace = await realpath(run.config.workspace);
    const fd = await openSelected(file);
    try {
      if (inside(workspace, file.path)) return relative(workspace, file.path);
      const dir = await mkdtemp(join(workspace, 'attachments-'));
      try {
        const name = '1-' + file.name.replace(/[^\p{L}\p{N}._-]/gu, '_').slice(-120);
        const target = join(dir, name);
        const out = await open(target, 'wx', 0o600);
        try {
          signal.throwIfAborted();
          if (file.size > 0) {
            await pipeline(fd.createReadStream({ end: file.size - 1 }), out.createWriteStream(), { signal });
          }
        } finally { await out.close(); }
        // A changed or replaced source must not leave a partial working copy.
        await (await openSelected(file)).close();
        return relative(workspace, target);
      } catch (err) { await rm(dir, { recursive: true, force: true }); throw err; }
    } finally { await fd.close(); }
  }
  return [
    { name: 'read_attachment_range', description: '按字节偏移读取本轮所选本地附件的一段。文本用 utf8，二进制用 base64；next_offset 为下一段的字节偏移。', operation: 'read',
      schema: rangeSchema, inputSchema: z.toJSONSchema(rangeSchema),
      call: async (run, args, signal) => {
        const { id, offset, length, encoding } = rangeSchema.parse(args);
        const file = selected(run, id);
        const fd = await openSelected(file);
        try {
          signal.throwIfAborted();
          const buffer = Buffer.alloc(Math.min(length, Math.max(0, file.size - offset)));
          const { bytesRead } = await fd.read(buffer, 0, buffer.length, offset);
          let end = bytesRead;
          if (!end && offset < file.size) throw new LocalError('local.invalid_attachment');
          if (encoding === 'utf8' && offset + end < file.size) {
            // Keep a multibyte character intact across adjacent pages.
            const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
            let text: string;
            try { text = decoder.decode(buffer.subarray(0, end), { stream: true }); }
            catch { throw new LocalError('local.attachment_not_utf8'); }
            if (end && !text) throw new LocalError('local.attachment_range_too_short');
            end = Buffer.byteLength(text);
          }
          return { content: buffer.subarray(0, end).toString(encoding), next_offset: offset + end, size: file.size, eof: offset + end >= file.size };
        } finally { await fd.close(); }
      } },
    { name: 'prepare_attachment', description: '为需要工作目录相对路径的工具准备本轮指定的一个附件。目录外的文件会按需流式复制，已有工作路径直接复用。', operation: 'write',
      schema: idSchema, inputSchema: z.toJSONSchema(idSchema),
      call: async (run, args, signal) => {
        const { id } = idSchema.parse(args);
        const file = selected(run, id);
        let cache = prepared.get(run);
        if (!cache) { cache = new Map(); prepared.set(run, cache); }
        let path = cache.get(id);
        if (!path) { path = stage(run, file, signal); cache.set(id, path); }
        try { return { path: await path }; } catch (err) { if (cache.get(id) === path) cache.delete(id); throw err; }
      } },
  ];
}
