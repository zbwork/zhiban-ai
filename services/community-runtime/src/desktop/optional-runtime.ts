import { createHash } from 'node:crypto';
import { execFile } from 'node:child_process';
import { createReadStream, existsSync, readFileSync } from 'node:fs';
import { copyFile, mkdir, mkdtemp, rename, rm, writeFile } from 'node:fs/promises';
import { DatabaseSync } from 'node:sqlite';
import { setTimeout as sleep } from 'node:timers/promises';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { LocalError } from './ledger.js';

type Component = 'python' | 'browser';
type Archive = { url: string; hash: string; entry: string };
const assets = fileURLToPath(new URL('../../assets/optional/', import.meta.url));
const requirements = join(assets, 'python-requirements.lock');
const specs: Record<string, Record<Component, Archive>> = JSON.parse(readFileSync(join(assets, 'components.json'), 'utf8'));
const platform = process.platform + '-' + process.arch;
const windows = process.platform === 'win32';
const componentVersion = (name: Component) => {
  const hash = createHash('sha256').update(JSON.stringify(specs[platform]?.[name] ?? {}));
  if (name === 'python') hash.update(readFileSync(requirements));
  return hash.digest('hex').slice(0, 16);
};
const versions = { python: componentVersion('python'), browser: componentVersion('browser') };
const cache = join(windows ? (process.env.LOCALAPPDATA || join(homedir(), 'AppData', 'Local')) : join(homedir(), 'Library', 'Caches'),
  'ReadyAgent', 'skill-components', platform);
export const componentStaging = join(cache, '.staging');
const exec = promisify(execFile);

export function optionalDirectory(name: Component): string {
  return join(cache, versions[name], name);
}

function ready(name: Component): boolean {
  const spec = specs[platform]?.[name];
  return !!spec && existsSync(join(optionalDirectory(name), '.complete')) && existsSync(join(optionalDirectory(name), spec.entry));
}

export function shellComponents(command: string, requested: readonly string[], pythonScope: boolean): Component[] {
  const components: Component[] = [];
  if (pythonScope || requested.includes('python') || /\b(?:python(?:3(?:\.12)?)?|pip3?|py)(?:\.exe)?\b|\.py\b/i.test(command)) components.push('python');
  if (requested.includes('browser') || /\b(?:playwright|chromium|chrome-headless-shell)\b/i.test(command)) components.push('browser');
  return components;
}

// Each employee owns a separate host process. An OS-backed transaction releases
// the install lock even if the app closes halfway through a download.
export async function ensureComponent(name: Component, signal: AbortSignal): Promise<string> {
  signal.throwIfAborted();
  if (ready(name)) return optionalDirectory(name);
  const archive = specs[platform]?.[name];
  if (!archive) throw new LocalError('local.component_unavailable');
  await mkdir(componentStaging, { recursive: true, mode: 0o700 });
  const lock = new DatabaseSync(join(componentStaging, name + '.sqlite'));
  try {
    for (;;) {
      signal.throwIfAborted();
      try { lock.exec('BEGIN IMMEDIATE'); break; }
      catch (error) {
        if ((error as {errcode?: number}).errcode !== 5) throw error;
        await sleep(250, undefined, {signal});
      }
    }
    if (ready(name)) return optionalDirectory(name);
    return await install(name, archive, signal);
  } finally {
    lock.close();
  }
}

async function install(name: Component, archive: Archive, signal: AbortSignal): Promise<string> {
  const destination = optionalDirectory(name);
  // The component lock makes it safe to discard an incomplete previous attempt.
  const work = join(componentStaging, name);
  await rm(work, {recursive: true, force: true, maxRetries: 3});
  await mkdir(work, {mode: 0o700});
  const stage = await mkdtemp(join(work, 'install-'));
  const output = join(stage, 'payload');
  const file = join(stage, 'download');
  const system = join(process.env.SystemRoot || 'C:\\Windows', 'System32');
  // Keep account credentials and user tool configuration out of installers.
  const env: NodeJS.ProcessEnv = { HOME: stage, USERPROFILE: stage, TMPDIR: stage, TEMP: stage, TMP: stage,
    PATH: windows ? system : '/usr/bin:/bin', ...(windows ? { SystemRoot: dirname(system), WINDIR: dirname(system) } : {}) };
  for (const key of ['HTTPS_PROXY', 'HTTP_PROXY', 'NO_PROXY', 'https_proxy', 'http_proxy', 'no_proxy', 'SSL_CERT_FILE']) {
    if (process.env[key]) env[key] = process.env[key];
  }
  const options = { cwd: stage, env, signal, windowsHide: true, timeout: 300000, maxBuffer: 1024 * 1024 };
  try {
    await mkdir(output);
    await exec(windows ? join(system, 'curl.exe') : '/usr/bin/curl',
      ['-q', '--fail', '--silent', '--show-error', '--location', '--proto', '=https', '--proto-redir', '=https',
        '--retry', '2', '--connect-timeout', '20', '--max-time', '240', '-o', file, archive.url], options);
    const digest = createHash('sha256');
    for await (const bytes of createReadStream(file)) digest.update(bytes);
    if (digest.digest('hex') !== archive.hash) throw Error('integrity');
    const target = name === 'browser' ? join(output, 'chromium_headless_shell-1243') : output;
    await mkdir(target, { recursive: true });
    await exec(windows ? join(system, 'tar.exe') : '/usr/bin/tar', ['-xf', file, '-C', target], options);
    if (!existsSync(join(output, archive.entry))) throw Error('archive layout');
    if (name === 'python') {
      const python = join(output, archive.entry);
      // pip writes absolute interpreter paths in console scripts (including
      // Windows .exe launchers). Generate these for the final cache location.
      const installWheels = [
        'import sys',
        'from pip._internal.cli.main import main',
        'from pip._internal.operations.install.wheel import PipScriptMaker',
        'from pip._vendor.distlib.scripts import enquote_executable',
        'PipScriptMaker.executable = enquote_executable(sys.argv[1])',
        'sys.exit(main(sys.argv[2:]))',
      ].join('\n');
      await exec(python, ['-I', '-c', installWheels, join(destination, archive.entry), '--isolated', '--disable-pip-version-check', 'install',
        '--index-url', 'https://pypi.org/simple', '--break-system-packages', '--only-binary=:all:', '--no-deps',
        '--no-cache-dir', '--no-warn-script-location', '--require-hashes', '-r', requirements], options);
      await exec(python, ['-I', '-B', '-c', 'import openpyxl, pptx, fitz, playwright.sync_api'], options);
      if (windows) await copyFile(python, join(dirname(python), 'python3.exe'));
    } else {
      await writeFile(join(target, 'INSTALLATION_COMPLETE'), '');
    }
    await writeFile(join(output, '.complete'), versions[name]);
    signal.throwIfAborted();
    await rm(destination, { recursive: true, force: true, maxRetries: 3 });
    await mkdir(dirname(destination), {recursive: true, mode: 0o700});
    await rename(output, destination);
    return destination;
  } catch {
    signal.throwIfAborted();
    throw new LocalError('local.component_unavailable');
  } finally {
    await rm(stage, { recursive: true, force: true, maxRetries: 3 });
  }
}
