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
