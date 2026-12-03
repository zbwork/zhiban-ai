import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, delimiter } from 'node:path';
import { EmployeeCliEngine, employeeCliModels, launcher } from '../dist/desktop/employee-cli.js';
import { homedir } from 'node:os';
import { win32 } from 'node:path';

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
