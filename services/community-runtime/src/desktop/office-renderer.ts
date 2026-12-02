import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, win32 } from 'node:path';

/** Host-owned discovery only: never execute a model-supplied path or a PATH shim. */
export function officeRenderer(
  platform: NodeJS.Platform = process.platform,
  env: NodeJS.ProcessEnv = process.env,
  exists: (path: string) => boolean = existsSync,
): { binary: string; readOnly: string[] } | undefined {
  if (platform === 'darwin') {
    const root = '/Applications/LibreOffice.app';
    const binary = root + '/Contents/MacOS/soffice';
    if (!exists(binary)) return undefined;
    return { binary, readOnly: [root, '/private/var/db/timezone',
      ...['/Library/Fonts', join(homedir(), 'Library/Fonts'), '/Applications/Microsoft PowerPoint.app/Contents/Resources/DFonts'].filter(exists)] };
  }
  if (platform !== 'win32') return undefined;
  const roots = [...new Set([env['ProgramW6432'], env['ProgramFiles'], env['ProgramFiles(x86)'],
    'C:\\Program Files', 'C:\\Program Files (x86)'].filter((path): path is string => !!path && win32.isAbsolute(path)))];
  for (const base of roots) {
    const root = win32.join(base, 'LibreOffice');
    // LibreOffice's console entry waits for headless conversion and captures diagnostics.
    const binary = win32.join(root, 'program', 'soffice.com');
    if (!exists(binary)) continue;
    const fonts = [win32.join(env['SystemRoot'] ?? 'C:\\Windows', 'Fonts'),
      ...(env['LOCALAPPDATA'] ? [win32.join(env['LOCALAPPDATA'], 'Microsoft', 'Windows', 'Fonts')] : [])];
    return { binary, readOnly: [root, ...fonts.filter(exists)] };
  }
  return undefined;
}
