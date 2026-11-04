import test from 'node:test';
import assert from 'node:assert/strict';
import { createMockAdapter } from '../src/mock-room.mjs';

// The preview's sample room shows my photos with and without a time, each with KakaoTalk's size, so the alignment can
// be checked without an account.
test('the sample room has my photos with and without a time, each sized', async () => {
  const adapter = createMockAdapter({ delay: async () => {} });
  const { roomToken } = await adapter.openRoom({ id: 'mock-1', title: '샘플', isSelf: false });
  const { messages } = await adapter.readRoom(roomToken, 'bottom');
  const mine = messages.filter(m => m.kind === 'photo' && m.mine && !(m.images?.length > 1));
  assert.ok(mine.some(m => m.time === null) && mine.some(m => m.time));
  assert.ok(mine.every(m => m.width > 0 && m.height > 0));
});
