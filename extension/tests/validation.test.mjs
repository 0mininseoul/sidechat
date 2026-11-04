import test from 'node:test';
import assert from 'node:assert/strict';
import { validateResponse } from '../src/bridge.mjs';

const request = { id: 'request-1', command: 'getVisibleChats' };
const makeList = () => ({
  version: 1, id: 'request-1', ok: true,
  data: {
    source: 'kakao-visible', observedAt: '2026-10-27T11:00:00Z', partial: true, firstRow: 0, rowCount: 1,
    chats: [{ id: 'visible-1', title: '<b>합성 테스트</b>', preview: null, time: null, unreadCount: null, isSelf: false }],
  },
});

test('accepts visible metadata while preserving missing fields and literal text', () => {
  const response = validateResponse(makeList(), request);
  assert.equal(response.data.chats[0].title, '<b>합성 테스트</b>');
  assert.equal(response.data.chats[0].unreadCount, null);
  assert.equal(response.data.chats[0].preview, null);
});

for (const [name, mutate] of [
  ['a response for another request', response => { response.id = 'request-2'; }],
  ['an unsupported version', response => { response.version = 2; }],
  ['a mock source in a visible response', response => { response.data.source = 'mock'; }],
  ['a nonpartial list that promises complete synchronization', response => { response.data.partial = false; }],
  ['a missing unread field', response => { delete response.data.chats[0].unreadCount; }],
  ['negative unread counts', response => { response.data.chats[0].unreadCount = -1; }],
  ['duplicate room IDs', response => { response.data.chats.push({ ...response.data.chats[0] }); }],
  ['an injected conversation body', response => { response.data.chats[0].messages = ['hidden text']; }],
  ['oversized previews', response => { response.data.chats[0].preview = 'x'.repeat(4001); }],
  ['non-ISO observation times', response => { response.data.observedAt = 'yesterday'; }],
  ['unexpected envelope keys', response => { response.rawPayload = 'private'; }],
  ['a missing row position', response => { delete response.data.firstRow; }],
  ['a negative row position', response => { response.data.firstRow = -1; }],
  ['a missing row count', response => { delete response.data.rowCount; }],
  ['more than 100 rooms', response => { response.data.chats = Array.from({ length: 101 }, (_, index) => ({ ...response.data.chats[0], id: `visible-${index}` })); }],
]) {
  test(`rejects ${name}`, () => {
    const response = makeList();
    mutate(response);
    assert.throws(() => validateResponse(response, request), { code: 'INVALID_RESPONSE' });
  });
}

test('a chat page says where the next page starts', () => {
  const pageRequest = { id: 'request-1', command: 'getChatPage' };
  const page = makeList();
  page.data.nextRow = 1;
  assert.equal(validateResponse(page, pageRequest).data.nextRow, 1);
  assert.throws(() => validateResponse(makeList(), pageRequest), { code: 'INVALID_RESPONSE' });
});

test('rejects unknown commands even when the response looks successful', () => {
  assert.throws(() => validateResponse(makeList(), { id: 'request-1', command: 'deleteMessage' }), { code: 'UNSUPPORTED_COMMAND' });
});

test('rejects real-looking IDs in mock data', () => {
  const response = makeList();
  response.data.source = 'mock';
  assert.throws(() => validateResponse(response, { id: 'request-1', command: 'getMockChats' }), { code: 'INVALID_RESPONSE' });
});

test('requires the host to explicitly declare read-only capabilities', () => {
  const response = { version: 1, id: 'request-1', ok: true, data: { readOnly: false, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] } };
  assert.throws(() => validateResponse(response, { id: 'request-1', command: 'hello' }), { code: 'INVALID_RESPONSE' });
});

test('discards native error text and returns only a safe error code', () => {
  const response = validateResponse({ version: 1, id: 'request-1', ok: false, error: { code: 'ACCESSIBILITY_DENIED', message: 'Private runtime detail' } }, request);
  assert.deepEqual(response, { ok: false, code: 'ACCESSIBILITY_DENIED' });
});

test('a list read may say which of KakaoTalk\'s two lists it shows', () => {
  const pageRequest = { id: 'request-1', command: 'getVisibleChats' };
  for (const tab of ['chats', 'openChats', null]) {
    const response = makeList();
    response.data.tab = tab;
    assert.equal(validateResponse(response, pageRequest).data.tab, tab);
  }
  assert.equal(Object.hasOwn(validateResponse(makeList(), pageRequest).data, 'tab'), false);
  const odd = makeList();
  odd.data.tab = 'friends';
  assert.throws(() => validateResponse(odd, pageRequest), { code: 'INVALID_RESPONSE' });
});
