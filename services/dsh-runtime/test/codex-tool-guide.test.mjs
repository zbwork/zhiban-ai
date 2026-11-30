import test from 'node:test';
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const root = process.env.COMMUNITY_RUNTIME_TEST_ROOT;
assert.ok(root, 'COMMUNITY_RUNTIME_TEST_ROOT must name a built runtime');
const { codexToolGuide, communityToolGuide, communityImageGuide } = await import(pathToFileURL(join(root, 'dist/desktop/community.js')));

test('Codex guide is a compact index without duplicating MCP schemas; DSH keeps the full backup', () => {
  const tools = [
    { name: 'image_generate', description: '通过当前任务模型平台真实生成并交付一张图片。必填 prompt。', inputSchema: { type: 'object', properties: { prompt: { type: 'string' } } } },
    { name: 'local_shell', description: '在已授权工作目录执行命令；可用 node 执行代码。', inputSchema: { type: 'object', properties: { command: { type: 'string' } } } },
  ];
  const codex = codexToolGuide(tools);
  assert.match(codex, /image_generate：通过当前任务模型平台真实生成并交付一张图片/);
  assert.match(codex, /local_shell：在已授权工作目录执行命令/);
  assert.doesNotMatch(codex, /"properties"|parameters/);
  assert.ok(codex.length < communityToolGuide(tools).length);
  assert.match(communityToolGuide(tools), /"parameters"/);
  // Page art and editable text are compatible when the artwork is generated without lettering.
  assert.match(communityImageGuide, /image_generate/);
  assert.match(communityImageGuide, /每页调用 image_generate/);
  assert.match(communityImageGuide, /gpt-image-2/);
  assert.match(communityImageGuide, /无字底图.*原生文本框/);
});
