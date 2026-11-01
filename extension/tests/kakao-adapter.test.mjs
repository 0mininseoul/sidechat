import test from 'node:test';
import assert from 'node:assert/strict';
import { createKakaoAdapter } from '../src/kakao-adapter.mjs';

function recordingBridge() {
  const calls = [];
  return { calls, request: (command, params) => { calls.push([command, params]); return Promise.resolve({}); } };
}

test('adapter maps each room action to one protocol command', async () => {
  const bridge = recordingBridge();
  const kakao = createKakaoAdapter(bridge);
  await kakao.openRoom({ id: 'visible-s-0', title: '합성', preview: '미리보기', time: null, unreadCount: 3, titleRows: 2 });
  await kakao.openRoom({ id: 'visible-s-1', title: '합성', preview: null, time: null, unreadCount: 0 });
  await kakao.readRoom('tok', 'older');
  await kakao.getImage('tok', 'img');
  await kakao.showInKakao('tok', 'item');
  await kakao.getDate('tok', 'date-1');
  await kakao.getLinkPreview('https://a.example/');
  await kakao.closeRoom('tok', '초안');
  await kakao.openCaptureSettings();
  assert.deepEqual(bridge.calls, [
    ['openRoom', { chatId: 'visible-s-0', title: '합성', preview: '미리보기', time: null, titleRows: 2 }],
    ['openRoom', { chatId: 'visible-s-1', title: '합성', preview: null, time: null, titleRows: null }],
    ['getRoomMessages', { roomToken: 'tok', position: 'older' }],
    ['getRoomImage', { roomToken: 'tok', imageId: 'img' }],
    ['showInKakao', { roomToken: 'tok', itemId: 'item' }],
    ['getRoomDate', { roomToken: 'tok', itemId: 'date-1' }],
    ['getLinkPreview', { url: 'https://a.example/' }],
    ['closeRoom', { roomToken: 'tok', draft: '초안' }],
    ['openCaptureSettings', undefined],
  ]);
});

test('sends carry fresh request IDs and photos travel as base64 with their format', async () => {
  const bridge = recordingBridge();
  const kakao = createKakaoAdapter(bridge);
  await kakao.sendText('tok', '안녕', '');
  await kakao.sendText('tok', '안녕', '');
  await kakao.stagePhoto('tok', new Blob(['AB'], { type: 'image/heif' }));
  await kakao.sendPhotos('tok', ['s-1']);
  const [first, second, photo, photos] = bridge.calls;
  assert.equal(first[0], 'sendMessage');
  assert.match(first[1].requestId, /^[A-Za-z0-9_-]{1,64}$/);
  assert.notEqual(first[1].requestId, second[1].requestId);
  assert.deepEqual(photo, ['stagePhoto', { roomToken: 'tok', format: 'heic', base64: 'QUI=' }]);
  assert.deepEqual(Object.keys(photos[1]), ['roomToken', 'stageIds', 'requestId']);
});
