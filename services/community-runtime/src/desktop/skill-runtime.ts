import { optionalDirectory } from './optional-runtime.js';
import { existsSync } from 'node:fs';
import { cp, mkdir, readdir, readFile, rename, rm } from 'node:fs/promises';
import { createHash, randomUUID } from 'node:crypto';
import { dirname, delimiter, join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { LocalError } from './ledger.js';
import { officeRenderer } from './office-renderer.js';

/** Only runtime dependencies, never the user's shell environment or credentials. */
export function skillRuntime(packageRoot: string) {
  const pythonRoot = join(optionalDirectory('python'), 'python');
  const pythonBin = process.platform === 'win32' ? pythonRoot : join(pythonRoot, 'bin');
  const python = join(pythonBin, process.platform === 'win32' ? 'python.exe' : 'python3');
  // Use the platform ripgrep binary from the runtime lockfile.
  const searchBin = join(packageRoot, 'node_modules', '@vscode', `ripgrep-${process.platform}-${process.arch}`, 'bin');
  const search = join(searchBin, process.platform === 'win32' ? 'rg.exe' : 'rg');
  const fonts = process.platform === 'darwin' ? ['/Library/Fonts', '/Applications/Microsoft PowerPoint.app/Contents/Resources/DFonts'] : [];
  const office = '/Applications/LibreOffice.app';
  const windowsOffice = process.platform === 'win32' ? officeRenderer() : undefined;
  // Playwright browser shared by the Node and Python Playwright packages (same pinned revision).
  const browsers = optionalDirectory('browser');
  const hasBrowser = existsSync(join(browsers, 'chromium_headless_shell-1243', 'INSTALLATION_COMPLETE'));
  const moduleRoot = join(packageRoot, 'node_modules');
  const npmRoot = process.platform === 'win32' ? join(dirname(process.execPath), 'node_modules/npm')
    : join(dirname(process.execPath), '../lib/node_modules/npm');
  const developerTools = process.platform === 'darwin' ? ['/Library/Developer/CommandLineTools'] : [];
  const esmHook = join(packageRoot, 'assets/bridge/esm-module-root.mjs');
  const readOnly = [pythonRoot, npmRoot, ...developerTools, ...(existsSync(search) ? [searchBin] : []), ...fonts, ...(process.platform === 'darwin' ? [office] : []), ...(hasBrowser ? [browsers] : []), esmHook].filter(existsSync);
  return {
    readOnly, pythonRoot: existsSync(python) ? pythonRoot : undefined, browser: hasBrowser,
    environment: (base: NodeJS.ProcessEnv): NodeJS.ProcessEnv => ({ ...base,
      PATH: [existsSync(python) ? pythonBin : '', existsSync(search) ? searchBin : '', process.platform === 'darwin' && existsSync(office) ? join(office, 'Contents/MacOS') : '', base.PATH].filter(Boolean).join(delimiter),
      PYTHONDONTWRITEBYTECODE: '1', PYTHONNOUSERSITE: '1',
      ...(hasBrowser ? { PLAYWRIGHT_BROWSERS_PATH: browsers, PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD: '1' } : {}),
      // On Windows, match confineWindows: skip ancestor lstat of the (AppContainer-unreadable) volume root.
      ...(existsSync(esmHook) && existsSync(moduleRoot) ? { READYAGENT_MODULE_ROOT: moduleRoot, NODE_OPTIONS: `${process.platform === 'win32' ? '--preserve-symlinks --preserve-symlinks-main ' : ''}--import="${pathToFileURL(esmHook).href}"` } : {}),
    }),
    description: existsSync(python) ? `技能执行环境：${process.platform === 'win32' ? 'python（兼容 python3）' : 'python3'} 为技能专用 Python 3.12，含 openpyxl、python-pptx、lxml、Pillow、PyMuPDF、fontTools、uharfbuzz、skia-pathops、PyYAML、Flask${hasBrowser ? '、playwright' : ''}。node 可直接 require/import 随包 pptxgenjs、pdf-lib${hasBrowser ? '、playwright' : ''} 等依赖（含技能自带 .mjs 脚本），不需要 npm install 或 pip install。${hasBrowser ? 'Node 与 Python 的 Playwright 共用缓存的 Chromium headless shell，chromium.launch() 无头模式直接可用（仅提供 headless shell，无完整版 Chromium，检测 chromium.executable_path 的脚本会误报缺少 playwright，以实际运行结果为准），不要下载浏览器或借用系统 Chrome。' : ''}技能脚本通过 local_shell 按原命令运行，不必复制单个脚本。${fonts.filter(existsSync).length ? '可读字体目录：' + fonts.filter(existsSync).join('、') + '。' : ''}${windowsOffice ? 'PPTX 转 PDF 使用 office_render_pdf（已检测到 Windows LibreOffice）；随后使用 PyMuPDF 渲染 PDF，再用 view_local_image 检查。' : ''}${existsSync(office) ? 'PPTX 转 PDF 使用 office_render_pdf，直接在 local_shell 调用 macOS soffice 会缺少 AppKit IPC。随后使用 PyMuPDF 渲染 PDF，再用 view_local_image 检查。该渲染器为 LibreOffice，与 PowerPoint 的字体和文本自适应可能不同。' : ''}` : 'Python 和 Chromium 首次使用时由宿主准备。执行依赖这些组件的脚本时在 local_shell 的 skill_components 中传 python 或 browser。',
  };
}

/** Content-addressed, credential-free package tree outside the private run state.
 * This lets shell tools read complete skills without granting access to the ledger or tokens. */
export async function materializeSkills(source: string, stateRoot: string): Promise<string> {
  const hash = createHash('sha256');
  async function visit(path: string, relative = ''): Promise<void> {
    for (const entry of (await readdir(path, { withFileTypes: true })).sort((a, b) => a.name.localeCompare(b.name))) {
      const name = relative + '/' + entry.name;
      if (entry.isSymbolicLink()) throw new LocalError('local.invalid_skills_path');
      hash.update(name + '\0');
      if (entry.isDirectory()) await visit(join(path, entry.name), name);
      else if (entry.isFile()) hash.update(await readFile(join(path, entry.name)));
      else throw new LocalError('local.invalid_skills_path');
    }
  }
  await visit(source);
  const parent = join(dirname(stateRoot), 'skill-packages');
  const target = join(parent, hash.digest('hex'));
  await mkdir(parent, { recursive: true, mode: 0o700 });
  if (!existsSync(target)) {
    const stage = join(parent, '.stage-' + randomUUID());
    try { await cp(source, stage, { recursive: true }); await rename(stage, target); }
    finally { await rm(stage, { recursive: true, force: true }); }
  }
  return target;
}
