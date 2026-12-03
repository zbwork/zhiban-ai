// Produce the per-architecture feed after signing/notarizing the final installer.
import { execFileSync } from 'node:child_process';
import { createPublicKey, verify } from 'node:crypto';
import { readFileSync, statSync, writeFileSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const app = fileURLToPath(new URL('../', import.meta.url));
const [file, keyFile] = process.argv.slice(2);
try {
  const artifact = resolve(file ?? '');
  const match = /^ReadyAgent_(\d+\.\d+\.\d+)_(macos_arm64\.dmg|macos_x64\.dmg|windows_x64\.exe)$/.exec(basename(artifact));
  if (!match) throw new Error('Use the final ReadyAgent_<version>_<platform>_<arch> installer.');
  const [, version, target] = match;
  const manifest = readFileSync(join(app, 'pubspec.yaml'), 'utf8');
  const build = /^version:\s*(\d+\.\d+\.\d+)\+([1-9]\d*)\s*$/m.exec(manifest);
  if (build?.[1] !== version) throw new Error('Installer version must match pubspec.yaml of the release checkout.');
  const windows = target.startsWith('windows');
  const platformArch = target.split('.')[0].replace('_', '-');
  const size = statSync(artifact).size;
  if (!size) throw new Error('The installer is empty.');
  const windowsPublic = join(app, 'windows/packaging/ed25519-public-key.txt');
  let signature;
  if (windows) {
    if (!keyFile) throw new Error('Pass the Windows release signing key file as the second argument.');
    const attrs = execFileSync(process.execPath, [join(app, 'scripts/sign_windows_update.mjs'), artifact, keyFile, windowsPublic], {encoding:'utf8'});
    signature = /sparkle:edSignature="([^"]+)"/.exec(attrs)?.[1];
  } else {
    const plist = join(app, 'macos/Runner/Info.plist');
    const rawPublic = execFileSync('plutil', ['-extract', 'SUPublicEDKey', 'raw', '-o', '-', plist], {encoding:'utf8'}).trim();
    signature = execFileSync(join(app, 'macos/Pods/Sparkle/bin/sign_update'), ['-p', ...(keyFile ? ['--ed-key-file', keyFile] : ['--account', 'ReadyAgentCommunity']), artifact], {encoding:'utf8'}).trim();
    // Verify the Keychain identity against the public key embedded in the client.
    const publicKey = createPublicKey({ key: Buffer.concat([
      Buffer.from('302a300506032b6570032100', 'hex'), Buffer.from(rawPublic, 'base64'),
    ]), format:'der', type:'spki' });
    if (!verify(null, readFileSync(artifact), publicKey, Buffer.from(signature, 'base64'))) {
      throw new Error('The Sparkle key does not match the Mac client.');
    }
  }
  if (!signature || Buffer.from(signature, 'base64').length !== 64) throw new Error('Missing Ed25519 signature.');
  const url = 'https://github.com/lightarrives/ReadyAgent/releases/download/v' + version + '/' + basename(artifact);
  const args = windows ? ' sparkle:installerArguments="/SP- /SILENT /NORESTART /READYAGENTUPDATE=1"' : '';
  const output = join(dirname(artifact), 'appcast-' + platformArch + '.xml');
  const xml = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>',
    '<title>ReadyAgent</title><item>',
    '<title>ReadyAgent ' + version + '</title>',
    '<sparkle:version>' + build[2] + '</sparkle:version>',
    '<sparkle:shortVersionString>' + version + '</sparkle:shortVersionString>',
    '<enclosure url="' + url + '" length="' + size + '" type="application/octet-stream" sparkle:edSignature="' + signature + '"' + args + ' />',
    '</item></channel></rss>', '',
  ].join('\n');
  writeFileSync(output, xml);
  console.log(output);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
