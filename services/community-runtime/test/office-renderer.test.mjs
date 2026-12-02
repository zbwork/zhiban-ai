import test from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { officeRenderer } = await import(pathToFileURL(join(root, 'dist/desktop/office-renderer.js')));

test('Windows renderer discovers fixed console binary in paths containing spaces and Chinese', () => {
  const binary = 'D:\\应用 程序\\LibreOffice\\program\\soffice.com';
  const systemFonts = 'C:\\Windows\\Fonts';
  const userFonts = 'C:\\Users\\测试 用户\\AppData\\Local\\Microsoft\\Windows\\Fonts';
  const files = new Set([binary, systemFonts, userFonts]);
  const found = officeRenderer('win32', {
    ProgramW6432: 'D:\\应用 程序', ProgramFiles: 'D:\\应用 程序',
    SystemRoot: 'C:\\Windows', LOCALAPPDATA: 'C:\\Users\\测试 用户\\AppData\\Local',
  }, path => files.has(path));
  assert.deepEqual(found, { binary, readOnly: ['D:\\应用 程序\\LibreOffice', systemFonts, userFonts] });
});

test('Windows renderer tries x86/default locations and never resolves a PATH executable', () => {
  const binary = 'C:\\Program Files (x86)\\LibreOffice\\program\\soffice.com';
  assert.equal(officeRenderer('win32', {}, path => path === binary)?.binary, binary);
  assert.equal(officeRenderer('win32', { PATH: 'C:\\malicious', ProgramFiles: 'relative' }, () => false), undefined);
  // A GUI executable alone is not a supported console installation.
  assert.equal(officeRenderer('win32', {}, path => path.endsWith('soffice.exe')), undefined);
});

test('macOS renderer retains its original binary and read grants; unsupported/missing stays unavailable', () => {
  const binary = '/Applications/LibreOffice.app/Contents/MacOS/soffice';
  assert.deepEqual(officeRenderer('darwin', {}, path => path === binary || path === '/Library/Fonts'), {
    binary, readOnly: ['/Applications/LibreOffice.app', '/private/var/db/timezone', '/Library/Fonts'],
  });
  assert.equal(officeRenderer('darwin', {}, () => false), undefined);
  assert.equal(officeRenderer('linux', {}, () => true), undefined);
});
