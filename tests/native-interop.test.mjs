import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { validateResponse } from '../extension/src/bridge.mjs';
import { versionProblem } from '../extension/src/protocol.mjs';

const identity = JSON.parse(readFileSync(new URL('../build/identity.json', import.meta.url)));
const binary = fileURLToPath(new URL('../build/SidechatHost.app/Contents/MacOS/SidechatHost', import.meta.url));

test('the built Swift host and extension validator interoperate on hello and mock data', () => {
  const requests = [
    { version: 1, id: 'interop-1', command: 'hello' },
    { version: 1, id: 'interop-2', command: 'getMockChats' },
  ];
  const input = Buffer.concat(requests.map(request => {
    const data = Buffer.from(JSON.stringify(request));
    const header = Buffer.alloc(4);
    header.writeUInt32LE(data.length);
    return Buffer.concat([header, data]);
  }));
  const process = spawnSync(binary, [identity.origin], { input, timeout: 5000 });
  assert.equal(process.status, 0);
  assert.equal(process.stderr.length, 0);
  let raw = process.stdout;
  const responses = requests.map(request => {
    const length = raw.readUInt32LE();
    const message = JSON.parse(raw.subarray(4, length + 4));
    raw = raw.subarray(length + 4);
    return validateResponse(message, request);
  });
  assert.equal(raw.length, 0);
  assert.equal(responses[0].data.readOnly, false);
  assert.equal(responses[0].data.hostVersion, JSON.parse(readFileSync(new URL('../package.json', import.meta.url))).version);
  assert.equal(responses[0].data.hostVersion, JSON.parse(readFileSync(new URL('../extension/manifest.json', import.meta.url))).version);
  assert.equal(versionProblem(responses[0].data, responses[0].data.hostVersion), null);
  assert.deepEqual(responses[0].data.capabilities, ['hello', 'getMockChats', 'getVisibleChats', 'getChatPage', 'getLinkPreview', 'openRoom', 'getRoomMessages', 'closeRoom', 'getRoomImage', 'getRoomDate', 'getRoomReply', 'showInKakao', 'sendMessage', 'stagePhoto', 'sendPhotos', 'openCaptureSettings', 'getWallpaper', 'claimHost', 'openAccessibilitySettings', 'getDiagnostics', 'setUsage', 'setChatTab', 'getChatLists']);
  assert.equal(responses[1].data.source, 'mock');
  assert.equal(responses[1].data.chats.length, 3);
  assert.deepEqual(responses[1].data.chats.map(chat => chat.id), ['mock-1', 'mock-2', 'mock-3']);
});
