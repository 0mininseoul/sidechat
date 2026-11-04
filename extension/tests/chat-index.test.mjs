import test from 'node:test';
import assert from 'node:assert/strict';
import { PAGE_ROOMS, appendPage, findRooms, mergeTop, titleRows } from '../src/chat-index.mjs';
import { MAX_PAGE_ROOMS } from '../src/protocol.mjs';

const room = (title, row = 0, more = {}) => ({ id: `visible-s-${row}`, title, preview: null, time: null, unreadCount: 0, isSelf: false, ...more });
const rooms = (...titles) => titles.map((title, row) => room(title, row));
const titles = chats => chats.map(chat => chat.title);
const ids = chats => chats.map(chat => chat.id);

test('the list is read 30 rooms at a time, in requests the protocol allows', () => {
  assert.equal(PAGE_ROOMS, 30);
  assert.equal(MAX_PAGE_ROOMS, 20);
});

test('a live read keeps every synced room and moves the changed ones to the top', () => {
  const merged = mergeTop(rooms('가', '나', '다', '라'), rooms('라', '가'));
  assert.deepEqual(titles(merged), ['라', '가', '나', '다']);
});

test('merged rooms are numbered by their new row', () => {
  assert.deepEqual(ids(mergeTop(rooms('가', '나', '다'), rooms('다'))), ['visible-s-0', 'visible-s-1', 'visible-s-2']);
});

test('a room that is new to the list joins the top without dropping any other', () => {
  assert.deepEqual(titles(mergeTop(rooms('가', '나'), rooms('새 방', '가'))), ['새 방', '가', '나']);
});

test('only one of two same-named rooms moves up', () => {
  const merged = mergeTop(rooms('같음', '나', '같음'), rooms('같음'));
  assert.deepEqual(titles(merged), ['같음', '나', '같음']);
});

test('a same-named room moves up by its own preview and time', () => {
  const list = [room('같음', 0, { preview: '하나' }), room('나', 1), room('같음', 2, { preview: '둘' })];
  const merged = mergeTop(list, [room('같음', 0, { preview: '둘' })]);
  assert.deepEqual(merged.map(chat => chat.preview), ['둘', '하나', null]);
});

test('a changed room with a unique name replaces its old row', () => {
  const list = [room('가', 0), room('나', 1, { preview: '옛 메시지' })];
  assert.deepEqual(mergeTop(list, [room('나', 0, { preview: '새 메시지' })]).map(chat => chat.preview), ['새 메시지', null]);
});

test('a changed room that could be either of two keeps both rather than lose one', () => {
  const list = [room('같음', 0, { preview: '하나' }), room('같음', 1, { preview: '둘' })];
  const merged = mergeTop(list, [room('같음', 0, { preview: '새 메시지' })]);
  assert.deepEqual(merged.map(chat => chat.preview), ['새 메시지', '하나', '둘']);
});

test('the self chat is not confused with a room of the same name', () => {
  const list = [room('이름', 0), room('다른 방', 1), room('이름', 2, { isSelf: true })];
  const merged = mergeTop(list, [room('이름', 0, { isSelf: true })]);
  assert.deepEqual(merged.map(chat => chat.isSelf), [true, false, false]);
});

test('a page extends the list and numbers its rooms by row', () => {
  const merged = appendPage(rooms('가', '나'), [room('다', 7), room('라', 8)]);
  assert.deepEqual(titles(merged), ['가', '나', '다', '라']);
  assert.deepEqual(ids(merged), ['visible-s-0', 'visible-s-1', 'visible-s-2', 'visible-s-3']);
});

test('a page repeating the end of the last one after rows moved down adds nothing twice', () => {
  assert.deepEqual(titles(appendPage(rooms('가', '나', '다'), [room('다', 2), room('라', 3)])), ['가', '나', '다', '라']);
});

test('identical rooms apart in the list both stay', () => {
  const merged = appendPage([room('같음', 0), room('가', 1)], [room('같음', 2), room('나', 3)]);
  assert.deepEqual(titles(merged), ['같음', '가', '같음', '나']);
});

test('several repeated rows are recognized together', () => {
  const merged = appendPage(rooms('가', '나', '다'), [room('나', 1), room('다', 2), room('라', 3)]);
  assert.deepEqual(titles(merged), ['가', '나', '다', '라']);
});

test('two rooms sharing a name stay apart when their rows differ', () => {
  const merged = appendPage([room('같음', 0, { preview: '하나' })], [room('같음', 1, { preview: '둘' })]);
  assert.equal(merged.length, 2);
});

test('search finds a room anywhere in the list, ignoring case', () => {
  assert.deepEqual(titles(findRooms([room('Aside 팀', 0), room('가족', 1)], 'aside')), ['Aside 팀']);
});

test('search finds the self chat by what KakaoTalk calls it', () => {
  assert.deepEqual(titles(findRooms([room('가족', 0), room('이름', 1, { isSelf: true })], '나와의')), ['이름']);
});

test('an empty search shows every room', () => {
  assert.equal(findRooms(rooms('가', '나'), '  ').length, 2);
});

test('the rooms sharing a name are only counted once the whole list is read', () => {
  const chats = rooms('같은 이름', '다른 이름', '같은 이름');
  assert.equal(titleRows(chats, '같은 이름', true), 2);
  assert.equal(titleRows(chats, '다른 이름', true), 1);
  assert.equal(titleRows(chats, '같은 이름', false), null);
  assert.equal(titleRows(chats, '없는 이름', true), null);
});
