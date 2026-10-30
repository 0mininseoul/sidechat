import test from 'node:test';
import assert from 'node:assert/strict';
import { messageParts } from '../src/message-parts.mjs';

const m = extra => ({ kind: 'text', mine: false, sender: '합성', time: null, text: null, unreadCount: 0, imageId: null, itemId: null, width: null, height: null, urls: [], ...extra });

test('an emoticon-only message is just a view button', () => {
  assert.deepEqual(messageParts(m({ kind: 'emoticon', itemId: 'emo-1' })), [{ type: 'emoticon', itemId: 'emo-1' }]);
});

test('an emoticon sent with text keeps both in one message', () => {
  assert.deepEqual(messageParts(m({ kind: 'emoticon', itemId: 'emo-2', text: '고마워요 https://a.example/x', urls: ['https://a.example/x'] })),
    [{ type: 'emoticon', itemId: 'emo-2' }, { type: 'text', text: '고마워요 https://a.example/x', url: 'https://a.example/x' }]);
});

test('other kinds map to one part each', () => {
  assert.deepEqual(messageParts(m({ text: '안녕' })), [{ type: 'text', text: '안녕', url: null }]);
  assert.deepEqual(messageParts(m({ kind: 'file', text: '자료.pdf' })), [{ type: 'file', name: '자료.pdf' }]);
  assert.deepEqual(messageParts(m({ kind: 'photo', imageId: 'p' })), [{ type: 'photo' }]);
  assert.deepEqual(messageParts(m({ kind: 'video', imageId: 'v' })), [{ type: 'video' }]);
  assert.deepEqual(messageParts(m({ kind: 'unknown' })), [{ type: 'unknown' }]);
});
