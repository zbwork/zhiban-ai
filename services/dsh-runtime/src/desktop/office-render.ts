import { mkdir, mkdtemp, readFile, realpath, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { z } from 'zod';
import type { DesktopTool } from './broker.js';
import { validateRelativePath } from './artifacts.js';
import { confineDesktop } from './confinement.js';
import { LocalError } from './ledger.js';
import { desktopEnvironment } from './platform.js';
import { runOwnedCommand } from './process.js';
import { writeWorkspaceBytes } from './workspace-files.js';
import { officeRenderer } from './office-renderer.js';

/** A fixed renderer gets AppKit IPC; arbitrary shell commands retain their original grants.
 * Only a confined copy of the selected input reaches Office, with an ephemeral user profile. */
export function officeRenderTool(opts: { privateRoot: string; brokerPort: number }): DesktopTool {
  const schema = z.object({ path: z.string().max(2048), output_path: z.string().max(2048) }).strict();
  return {
    name: 'office_render_pdf', operation: 'write', schema, inputSchema: z.toJSONSchema(schema),
    description: '将工作目录中的 PPTX 渲染为 PDF，供逐页视觉检查；参数 path 为 PPTX 相对路径，output_path 为新 PDF 相对路径，不覆盖已有文件。支持已安装 LibreOffice 的 macOS 和 Windows（Windows 使用 Program Files 下的标准安装目录）。使用隔离配置和固定渲染程序，不执行任意命令。LibreOffice 与 PowerPoint 的字体、文本自适应可能不同，结构验证通过不代表视觉验收通过。',
    call: async (run, args, signal) => {
      const a = schema.parse(args);
      validateRelativePath(a.path); validateRelativePath(a.output_path);
      if (!a.path.toLowerCase().endsWith('.pptx') || !a.output_path.toLowerCase().endsWith('.pdf')) throw new LocalError('local.office_invalid_format');
      const renderer = officeRenderer();
      if (!renderer) throw new LocalError('local.office_renderer_unavailable');
      const workspace = await realpath(run.config.workspace);
      // OSL's Unix socket name must fit sockaddr_un; the system's long temp path cannot.
      const scratch = await realpath(await mkdtemp(process.platform === 'darwin' ? '/private/tmp/zbr-' : join(tmpdir(), 'zbr-')));
      try {
        await mkdir(join(scratch, 'out')); await mkdir(join(scratch, 'profile/user'), { recursive: true });
        await writeFile(join(scratch, 'profile/user/registrymodifications.xcu'), '<?xml version="1.0"?><oor:items xmlns:oor="http://openoffice.org/2001/registry"><item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop></item></oor:items>');
        const copy = "const fs=require('node:fs');const a=JSON.parse(fs.readFileSync(0,'utf8'));const fd=fs.openSync(a.path,fs.constants.O_RDONLY|fs.constants.O_NOFOLLOW);try{const st=fs.fstatSync(fd);if(!st.isFile()||st.size>32000000)throw Error('invalid');fs.writeFileSync(a.target,fs.readFileSync(fd),{flag:'wx'});}finally{fs.closeSync(fd)}";
        const copied = await runOwnedCommand(confineDesktop([process.execPath, '-e', copy], { readOnly: [workspace], readWrite: [scratch], deny: [opts.privateRoot], brokerPort: opts.brokerPort }), {
          cwd: workspace, env: desktopEnvironment(scratch), signal, input: JSON.stringify({ path: a.path, target: join(scratch, 'input.pptx') }),
        });
        if (copied.code !== 0) throw new LocalError('local.office_access_denied');
        const argv = confineDesktop([renderer.binary, '-env:UserInstallation=' + pathToFileURL(join(scratch, 'profile')).href, '--headless', '--convert-to', 'pdf', '--outdir', join(scratch, 'out'), join(scratch, 'input.pptx')], {
          readOnly: renderer.readOnly, readWrite: [scratch], brokerPort: 1, officeRender: true,
          ...(process.platform === 'win32' ? { limits: { cpuSeconds: 120, maxRssMb: 2048, maxProcesses: 32 } } : {}),
        });
        // Directory enumeration of ancestors is needed by the Office URL resolver, not their files.
        if (process.platform === 'darwin') argv[2] += '\n(allow file-read-data (literal "/private") (literal "/private/tmp"))';
        const result = await runOwnedCommand(argv, {
          cwd: scratch, env: { ...desktopEnvironment(scratch), ...(process.platform === 'darwin' ? { OSL_SOCKET_PATH: scratch } : {}) }, signal, timeoutMs: 180_000,
          limits: { cpuSeconds: 120, maxRssMb: 2048, maxProcesses: 32, intervalMs: 1000 },
        });
        const pdf = await readFile(join(scratch, 'out/input.pdf')).catch(() => undefined);
        if (result.code !== 0 || !pdf || pdf.subarray(0, 5).toString() !== '%PDF-') throw new LocalError('local.office_render_failed');
        await writeWorkspaceBytes(workspace, a.output_path, pdf, opts, signal);
        return { path: a.output_path, bytes: pdf.length, renderer: 'LibreOffice', next_step: '使用 PyMuPDF 渲染各页，再调用 view_local_image 检查；注意 LibreOffice 与 PowerPoint 的文本自适应差异。' };
      } finally { await rm(scratch, { recursive: true, force: true, ...(process.platform === 'win32' ? { maxRetries: 3, retryDelay: 200 } : {}) }); }
    },
  };
}
