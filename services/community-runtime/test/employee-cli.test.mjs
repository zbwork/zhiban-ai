import test, { beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, rm } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { join, delimiter, win32 } from 'node:path';
import { EmployeeCliEngine, employeeCliModels, employeeCliReadiness, launcher, managedWindowsExecutable } from '../dist/desktop/employee-cli.js';

// Opt in after installing both CLIs in an isolated profile using the Bridge.
// An unrelated global installation must never make this acceptance test pass.
test('one-click Windows engines load real model menus', {
  skip: process.platform !== 'win32' || process.env.READYAGENT_TEST_MANAGED_CLI !== '1',
}, async () => {
  for (const vendor of ['codex', 'claude']) {
    const shim = join(homedir(), '.local', 'bin', vendor + '.cmd');
    const reference = /^rem target=(.+)$/m.exec(await readFile(shim, 'ascii'))?.[1];
    assert.ok(reference);
    assert.deepEqual(await launcher(vendor), [win32.resolve(win32.dirname(shim), reference.trimEnd())]);
    const {models} = await employeeCliModels(vendor);
    assert.ok(Object.keys(models).length > 0, vendor);
  }
});

// A machine with a managed CLI installed must not run it in fixture tests.
let priorHome, testHome;
beforeEach(async () => {
  if (process.platform === 'win32') return;
  priorHome = process.env.HOME;
  testHome = await mkdtemp(join(tmpdir(), 'readyagent-test-home-'));
  process.env.HOME = testHome;
});
afterEach(async () => {
  if (process.platform === 'win32') return;
  if (priorHome === undefined) delete process.env.HOME;
  else process.env.HOME = priorHome;
  await rm(testHome, { recursive: true, force: true });
});

test(
  'each employee resumes its one binding after restart and never resumes another employee',
  { skip: process.platform === 'win32' },
  async () => {
    const root = await mkdtemp(join(tmpdir(), 'employee-cli-'));
    const oldPath = process.env.PATH;
    const bin = join(root, 'bin');
    await mkdir(bin);
    try {
      for (const vendor of ['claude', 'codex']) {
        await writeFile(
          join(bin, vendor),
          `#!${process.execPath}
const {randomUUID} = require('node:crypto');
const {appendFileSync} = require('node:fs');
const args = process.argv.slice(2);
if (args[0] === '--version') { console.log('${vendor === 'claude' ? '2.1.1 (Claude Code)' : 'codex-cli 1.0.0'}'); process.exit(0); }
const resume = args.indexOf('${vendor === 'claude' ? '--resume' : 'resume'}');
const id = resume < 0 ? randomUUID() : args[resume + 1];
let prompt = '';
process.stdin.setEncoding('utf8').on('data', s => prompt += s).on('end', () => {
  appendFileSync('calls.jsonl', JSON.stringify({id, resumed:resume >= 0, routed:process.env.ANTHROPIC_BASE_URL === 'https://gateway.invalid' &&
    process.env.ANTHROPIC_API_KEY === 'fixture-only' && args.includes('--setting-sources') &&
    !args.includes('fixture-only'), model:args.includes('--model') ? args[args.indexOf('--model') + 1] : null, prompt})+'\\n');
  const emit = event => console.log(JSON.stringify(event));
  if ('${vendor}' === 'claude') {
    emit({type:'system',subtype:'init',session_id:id});
    emit({type:'result',subtype:'success',result:'ok'});
  } else {
    emit({type:'thread.started',thread_id:id});
    emit({type:'item.completed',item:{type:'agent_message',text:'ok'}});
    emit({type:'turn.completed'});
  }
});`,
          { mode: 0o700 },
        );
      }
      process.env.PATH = bin + delimiter + oldPath;
      const turn = async (employee, engine, cliModel) => {
        const adapter = new EmployeeCliEngine(join(root, employee), 'http://127.0.0.1:12345');
        const frames = [];
        const outcome = await adapter.run({
          task: { run: 'run', messageId: 'msg', engine, message: 'user prompt' },
          cliModel,
          claudeRoute: engine === 'claude' && cliModel ?
            {baseURL:'https://gateway.invalid', apiKey:'fixture-only'} : undefined,
          history: '[{"role":"user","content":"history marker"}]',
          persona: 'employee instructions',
          credential: 'test-run-token',
          signal: new AbortController().signal,
          onFrame: (event) => frames.push(event),
        });
        assert.equal(outcome.kind, 'completed');
        assert.equal(frames.at(-1).data.blocks[0].text, 'ok');
        const rows = (await readFile(join(root, employee, 'cwd', 'calls.jsonl'), 'utf8')).trim().split('\n');
        return JSON.parse(rows.at(-1));
      };
      for (const engine of ['claude', 'codex']) {
        const one = await turn(engine + '-A', engine, 'model-a'),
          two = await turn(engine + '-A', engine, 'model-b');
        const other = await turn(engine + '-B', engine);
        assert.equal(one.routed, engine === 'claude');
        assert.equal(two.routed, engine === 'claude');
        assert.equal(other.routed, false);
        assert.equal(one.model, 'model-a');
        assert.equal(two.model, 'model-b');
        assert.equal(other.model, null);
        assert.equal(one.resumed, false);
        assert.equal(two.resumed, true);
        assert.equal(one.id, two.id);
        assert.notEqual(one.id, other.id);
        assert.match(one.prompt, /history marker/);
        assert.doesNotMatch(two.prompt, /history marker/);
        const switched = await turn(engine + '-A', engine === 'codex' ? 'claude' : 'codex');
        assert.equal(switched.resumed, false);
        assert.notEqual(switched.id, two.id);
        assert.match(switched.prompt, /history marker/);
      }
    } finally {
      process.env.PATH = oldPath;
      await rm(root, { recursive: true, force: true });
    }
  },
);

test('bridge-installed Windows CLIs resolve to their retained executables', () => {
  const bin = String.raw`C:\Users\员工 A\.local\bin`;
  const shim = ref => [
    '@echo off', 'rem readyagent-local-bridge launcher v1', 'rem target=' + ref,
    '"%~dp0' + ref + '" %*', 'exit /b %ERRORLEVEL%', '',
  ].join('\r\n');
  const codex = String.raw`..\..\.codex\packages\standalone\0.154.0\bin\codex.exe`;
  const claude = String.raw`..\share\claude\versions\2.1.30.exe`;
  assert.equal(managedWindowsExecutable(bin, 'codex', shim(codex)),
    String.raw`C:\Users\员工 A\.codex\packages\standalone\0.154.0\bin\codex.exe`);
  assert.equal(managedWindowsExecutable(bin, 'claude', shim(claude)),
    String.raw`C:\Users\员工 A\.local\share\claude\versions\2.1.30.exe`);
  for (const [vendor, ref] of [['codex', codex], ['claude', claude]]) {
    const legacy = shim(ref).replace('readyagent-local-bridge', 'zhiban-local-bridge');
    assert.equal(managedWindowsExecutable(bin, vendor, legacy), managedWindowsExecutable(bin, vendor, shim(ref)));
    assert.equal(managedWindowsExecutable(bin, vendor, legacy + 'extra command'), undefined);
  }
  assert.equal(managedWindowsExecutable(bin, 'claude', shim(codex)), undefined);
  assert.equal(managedWindowsExecutable(bin, 'codex', shim(codex.replace('0.154.0', '..'))), undefined);
  assert.equal(managedWindowsExecutable(bin, 'claude', shim(claude) + 'extra command'), undefined);
});

test('a missing Codex transcript recovers from local history only before the turn starts', async () => {
  const dir = await mkdtemp(join(tmpdir(), 'employee-resume-'));
  const saved = Object.fromEntries(['PATH', 'APPDATA', 'HOME', 'USERPROFILE', 'READYAGENT_LOCAL_BRIDGE']
    .map(key => [key, process.env[key]]));
  const old = 'aaaaaaaa-0000-4000-8000-000000000000';
  const next = 'bbbbbbbb-0000-4000-8000-000000000000';
  try {
    Object.assign(process.env, { PATH: dir, HOME: dir, USERPROFILE: dir, APPDATA: dir,
      READYAGENT_LOCAL_BRIDGE: join(dir, 'absent.exe') });
    const pkg = join(dir, 'npm/node_modules/@openai/codex');
    await mkdir(pkg, { recursive: true });
    await writeFile(join(pkg, 'package.json'), '{"bin":{"codex":"codex.cjs"}}');
    const fixture = `#!${process.execPath}
const fs = require('node:fs');
if (process.argv.includes('--version')) { console.log('codex-cli 1.0'); process.exit(0); }
const emit = e => console.log(JSON.stringify(e));
const text = fs.readFileSync(0, 'utf8');
fs.appendFileSync('attempts', JSON.stringify(text)+'\\n');
if (process.argv.includes('resume')) {
  if (text.includes('already started')) emit({type:'turn.started'});
  console.error('thread/resume failed: no rollout found for thread id ${old}'); process.exit(1);
}
emit({type:'thread.started',thread_id:'${next}'});
emit({type:'item.completed',item:{type:'agent_message',text:'ok'}});
emit({type:'turn.completed'});`;
    await writeFile(process.platform === 'win32' ? join(pkg, 'codex.cjs') : join(dir, 'codex'),
      fixture, { mode: 0o700 });
    for (const started of [false, true]) {
      const root = join(dir, started ? 'started' : 'rejected');
      await mkdir(root);
      const binding = join(root, 'session.json');
      await writeFile(binding, JSON.stringify({ vendor: 'codex', id: old }));
      const engine = new EmployeeCliEngine(root, 'http://127.0.0.1:12345');
      const outcome = await engine.run({ task: { run: 'run', messageId: 'msg', engine: 'codex',
        message: started ? 'already started' : 'resume' }, history: 'previous conversation',
        persona: '', credential: 'fixture-token', signal: new AbortController().signal });
      const attempts = (await readFile(join(root, 'cwd/attempts'), 'utf8')).trim().split('\n');
      assert.equal(attempts.length, started ? 1 : 2);
      if (!started) assert.match(attempts[1], /previous conversation/);
      assert.equal(outcome.kind, started ? 'died' : 'completed');
      assert.equal(JSON.parse(await readFile(binding)).id, started ? old : next);
    }
  } finally {
    for (const [key, value] of Object.entries(saved)) {
      if (value === undefined) delete process.env[key]; else process.env[key] = value;
    }
    await rm(dir, { recursive: true, force: true });
  }
});

test('official checks guide signed-out users and managed checks need only a runnable CLI', {
  skip: process.platform === 'win32',
}, async () => {
  const bin = await mkdtemp(join(tmpdir(), 'employee check '));
  const oldPath = process.env.PATH;
  try {
    process.env.PATH = bin + delimiter + oldPath;
    for (const vendor of ['claude', 'codex']) {
      const path = join(bin, vendor);
      const loginArgs = vendor === 'claude' ? 'auth status' : 'login status';
      const command = vendor === 'claude' ? 'auth login' : 'login';
      for (const signedIn of [false, true]) {
        const response = vendor === 'claude' ? JSON.stringify({ loggedIn: signedIn }) :
          signedIn ? 'Logged in using ChatGPT' : 'Not logged in';
        await writeFile(path, `#!${process.execPath}
const args = process.argv.slice(2).join(' ');
if (args === '--version') { console.log('${vendor === 'claude' ? '2.1.1 (Claude Code)' : 'codex-cli 1.0.0'}'); process.exit(0); }
if (args !== '${loginArgs}') process.exit(2);
console.${vendor === 'codex' ? 'error' : 'log'}(${JSON.stringify(response)});
process.exit(${signedIn ? 0 : 1});`, { mode: 0o700 });
        assert.deepEqual(await employeeCliReadiness(vendor, true), signedIn
          ? { status: 'ready' } : { status: 'login', command: "'" + path + "' " + command });
        assert.deepEqual(await employeeCliReadiness(vendor, false), { status: 'ready' });
      }
      await writeFile(path, `#!${process.execPath}
if (process.argv[2] !== '--version') process.exit(2);
console.log('${vendor === 'claude' ? '2.1.1 (Claude Code)' : 'codex-cli 1.0.0'}');`);
      assert.deepEqual(await employeeCliReadiness(vendor, true), { status: 'error' });
      assert.deepEqual(await employeeCliReadiness(vendor, false), { status: 'ready' });
    }
  } finally {
    process.env.PATH = oldPath;
    await rm(bin, { recursive: true, force: true });
  }
});

test('managed CLI wins over a desktop executable inherited on PATH', { skip: process.platform === 'win32' }, async () => {
  const previous = process.env.PATH;
  const desktop = join(testHome, 'ChatGPT.app/Contents/Resources');
  const managed = join(testHome, '.local/bin');
  await mkdir(desktop, { recursive: true });
  await mkdir(managed, { recursive: true });
  // Only the managed binary can return an official login status successfully.
  await writeFile(join(desktop, 'codex'), '#!/bin/sh\necho "codex-cli 0.1"\n[ "$1" = "--version" ]\n', { mode: 0o700 });
  await writeFile(join(managed, 'codex'), '#!/bin/sh\necho "codex-cli 0.1"\n', { mode: 0o700 });
  try {
    process.env.PATH = desktop;
    assert.deepEqual(await employeeCliReadiness('codex', true), { status: 'ready' });
  } finally { process.env.PATH = previous; }
});
