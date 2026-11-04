import test from 'node:test';
import assert from 'node:assert/strict';
import { mergeThread, messageKey } from '../src/thread-merge.mjs';

const m = (text, extra = {}) => ({ kind: 'text', mine: false, sender: '합성', time: '오후 3:00', text, unreadCount: 0,
  imageId: null, itemId: null, width: null, height: null, urls: [], ...extra });
const texts = result => result.messages.map(message => message.text);

test('first read takes every visible message', () => {
  const result = mergeThread([], [m('a'), m('b')], 'bottom');
  assert.deepEqual(texts(result), ['a', 'b']);
  assert.equal(result.appended, 2);
  assert.equal(result.gap, false);
});

test('appends only new bottom messages', () => {
  const result = mergeThread([m('a'), m('b'), m('c')], [m('b'), m('c'), m('d'), m('e')], 'bottom');
  assert.deepEqual(texts(result), ['a', 'b', 'c', 'd', 'e']);
  assert.equal(result.appended, 2);
});

test('updates unread counts without duplicating', () => {
  const result = mergeThread([m('a', { unreadCount: 2 }), m('b', { unreadCount: 2 })], [m('a', { unreadCount: 1 }), m('b', { unreadCount: 0 })], 'bottom');
  assert.deepEqual(result.messages.map(message => message.unreadCount), [1, 0]);
  assert.equal(result.appended, 0);
  assert.equal(messageKey(m('a', { unreadCount: 5, imageId: 'x' })), messageKey(m('a')));
});

test('keeps two identical texts in order', () => {
  assert.deepEqual(texts(mergeThread([m('a'), m('b')], [m('b'), m('b'), m('c')], 'bottom')), ['a', 'b', 'b', 'c']);
  assert.deepEqual(texts(mergeThread([m('a'), m('b'), m('b')], [m('b'), m('b'), m('c')], 'bottom')), ['a', 'b', 'b', 'c']);
});

test('a longer visible window than the known thread replaces it from the top', () => {
  assert.deepEqual(texts(mergeThread([m('b'), m('c')], [m('a'), m('b'), m('c'), m('d')], 'bottom')), ['a', 'b', 'c', 'd']);
});

test('prepends older messages without duplicates', () => {
  const result = mergeThread([m('c'), m('d'), m('e')], [m('a'), m('b'), m('c'), m('d')], 'older');
  assert.deepEqual(texts(result), ['a', 'b', 'c', 'd', 'e']);
  assert.equal(result.prepended, 2);
  assert.deepEqual(texts(mergeThread([m('b'), m('x')], [m('a'), m('b'), m('b')], 'older')), ['a', 'b', 'b', 'x']);
});

test('reports a gap when nothing overlaps', () => {
  const bottom = mergeThread([m('a')], [m('y'), m('z')], 'bottom');
  assert.equal(bottom.gap, true);
  assert.deepEqual(texts(bottom), ['y', 'z']);
  const older = mergeThread([m('c')], [m('x'), m('y')], 'older');
  assert.equal(older.gap, true);
  assert.deepEqual(texts(older), ['c']);
  assert.equal(older.prepended, 0);
});

test('a time that moves to a newer message in the same minute still overlaps', () => {
  // KakaoTalk shows a time only on the last message of each minute, so the message before loses it.
  const before = [m('x', { time: '오후 2:58' }), m('a', { time: '오후 2:59' }), m('b', { time: '오후 3:00' })];
  const after = [m('a', { time: '오후 2:59' }), m('b', { time: null }), m('c', { time: '오후 3:00' })];
  const result = mergeThread(before, after, 'bottom');
  assert.equal(result.gap, false);
  assert.deepEqual(texts(result), ['x', 'a', 'b', 'c']);
  assert.equal(result.appended, 1);
  assert.equal(result.messages[2].time, null);
});

test('two times that are both shown and differ still mean different messages', () => {
  assert.equal(mergeThread([m('a', { time: '오후 2:59' })], [m('a', { time: '오후 3:01' }), m('z')], 'bottom').gap, true);
  assert.equal(mergeThread([m('a', { time: '오후 3:01' })], [m('a', { time: '오후 2:59' })], 'older').gap, true);
});

// The host names a sender only from a profile row it has read, so the first rows of a read can come without a
// name: the profile sits above the rows it read. The next read in either direction may name them.
test('an older read that names the sender of the top messages still overlaps', () => {
  const before = [m('c', { sender: null }), m('d', { sender: null }), m('e', { mine: true, sender: null })];
  const older = [m('a'), m('b'), m('c'), m('d'), m('e', { mine: true, sender: null })];
  const result = mergeThread(before, older, 'older');
  assert.equal(result.gap, false);
  assert.deepEqual(texts(result), ['a', 'b', 'c', 'd', 'e']);
  assert.equal(result.prepended, 2);
  assert.deepEqual(result.messages.map(message => message.sender), ['합성', '합성', '합성', '합성', null]);
});

test('a bottom read that starts inside a run keeps the sender the thread knows', () => {
  const before = [m('a'), m('b'), m('c')];
  const after = [m('b', { sender: null }), m('c', { sender: null }), m('d', { sender: null })];
  const result = mergeThread(before, after, 'bottom');
  assert.equal(result.gap, false);
  assert.deepEqual(texts(result), ['a', 'b', 'c', 'd']);
  assert.equal(result.appended, 1);
  assert.deepEqual(result.messages.map(message => message.sender), ['합성', '합성', '합성', '합성']);
});

test('two senders that are both named and differ still mean different messages', () => {
  assert.equal(mergeThread([m('a', { sender: '가' })], [m('a', { sender: '나' }), m('z')], 'bottom').gap, true);
  assert.equal(mergeThread([m('a', { sender: '가' })], [m('x'), m('a', { sender: '나' })], 'older').gap, true);
});
