import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { generateKeyPairSync, verify } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

for (const target of ['windows-x64', 'macos-arm64', 'macos-x64']) {
  const windows = target.startsWith('windows');
  const sparkle = fileURLToPath(new URL('../macos/Pods/Sparkle', import.meta.url));
  test('release feed signs the final bytes for ' + target, {
    skip: !windows && (process.platform !== 'darwin' || !existsSync(sparkle)),
  }, (t) => {
    const root = mkdtempSync(join(tmpdir(), 'readyagent-appcast-'));
    t.after(() => rmSync(root, {recursive:true, force:true}));
    for (const dir of ['scripts', 'windows/packaging', 'macos/Runner', 'macos/Pods']) {
      mkdirSync(join(root, dir), {recursive:true});
    }
    for (const file of ['sign_windows_update.mjs', 'community_update_feed.mjs']) {
      copyFileSync(new URL(file, import.meta.url), join(root, 'scripts', file));
    }
    const {publicKey, privateKey} = generateKeyPairSync('ed25519');
    const rawPublic = publicKey.export({format:'der', type:'spki'}).subarray(-32).toString('base64');
    const keyFile = join(root, 'fixture-key');
    if (windows) {
      writeFileSync(join(root, 'windows/packaging/ed25519-public-key.txt'), rawPublic);
      writeFileSync(keyFile, privateKey.export({format:'pem',type:'pkcs8'}), {mode:0o600});
    } else {
      symlinkSync(sparkle, join(root, 'macos/Pods/Sparkle'));
      writeFileSync(join(root, 'macos/Runner/Info.plist'),
          '<plist version="1.0"><dict><key>SUPublicEDKey</key><string>' + rawPublic + '</string></dict></plist>');
      writeFileSync(keyFile, privateKey.export({format:'der',type:'pkcs8'}).subarray(-32).toString('base64'), {mode:0o600});
    }
    writeFileSync(join(root, 'pubspec.yaml'), 'version: 1.0.7+10702\n');
    const name = 'ReadyAgent_1.0.7_' + target.replace('-', '_') + (windows ? '.exe' : '.dmg');
    const artifact = join(root, name);
    const bytes = Buffer.from('isolated release fixture');
    writeFileSync(artifact, bytes);
    execFileSync(process.execPath, [join(root, 'scripts/community_update_feed.mjs'), artifact, keyFile]);
    const xml = readFileSync(join(root, 'appcast-' + target + '.xml'), 'utf8');
    assert(xml.includes('/v1.0.7/' + name + '"'));
    assert(xml.includes('<sparkle:version>10702</sparkle:version>'));
    assert(xml.includes('length="' + bytes.length + '"'));
    const signature = Buffer.from(/sparkle:edSignature="([^"]+)"/.exec(xml)[1], 'base64');
    assert(verify(null, bytes, publicKey, signature));
    assert.equal(xml.includes('/READYAGENTUPDATE=1'), windows);
  });
}
