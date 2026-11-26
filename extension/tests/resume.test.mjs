import test from 'node:test';
import assert from 'node:assert/strict';
import { forgetLastRoom, readCachedList, readCachedRoom, readLastRoom, readLive, readTab, resume, saveCachedList, saveCachedRoom, saveDraft, saveLastRoom, saveLive, saveTab } from '../src/resume.mjs';

function localFixture() {
  const stored = new Map();
  return { stored, getItem: key => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, value), removeItem: key => stored.delete(key) };
}

function sessionFixture() {
  const stored = {};
  return {
    stored,
    get: async keys => Object.fromEntries([keys].flat().filter(key => key in stored).map(key => [key, stored[key]])),
    set: async items => { Object.assign(stored, items); },
    remove: async keys => { for (const key of [keys].flat()) delete stored[key]; },
  };
}

const chat = { id: 'visible-s-4', title: '합성 방', preview: '합성 미리보기', time: '오후 3:00', unreadCount: 2, isSelf: false };
const blocked = () => { throw new Error('blocked'); };

test('connecting is on from the start until it is turned off', () => {
  const storage = localFixture();
  assert.equal(readLive(storage), true);
  saveLive(storage, false);
  assert.equal(readLive(storage), false);
  saveLive(storage, true);
  assert.equal(readLive(storage), true);
});

test('blocked local storage only means starting offline', () => {
  const storage = { getItem: blocked, setItem: blocked, removeItem: blocked };
  assert.equal(readLive(storage), false);
  saveLive(storage, true);
  saveLive(storage, false);
});

test('the last room comes back without its old unread count', async () => {
  const session = sessionFixture();
  await saveLastRoom(session, chat);
  assert.deepEqual(await readLastRoom(session), { id: chat.id, title: chat.title, preview: chat.preview, time: chat.time, isSelf: false });
});

test('a forgotten room does not come back', async () => {
  const session = sessionFixture();
  await saveLastRoom(session, chat);
  await forgetLastRoom(session);
  assert.equal(await readLastRoom(session), null);
});

test('text kept while typing comes back with its room', async () => {
  const session = sessionFixture();
  await saveLastRoom(session, chat);
  await saveDraft(session, '쓰던 글');
  assert.equal((await readLastRoom(session)).draft, '쓰던 글');
});

test('text erased while typing stays erased', async () => {
  const session = sessionFixture();
  await saveLastRoom(session, chat);
  await saveDraft(session, '');
  assert.equal((await readLastRoom(session)).draft, '');
});

test('forgetting a room forgets its text too', async () => {
  const session = sessionFixture();
  await saveLastRoom(session, chat);
  await saveDraft(session, '쓰던 글');
  await forgetLastRoom(session);
  assert.deepEqual(session.stored, {});
});

test('text with no room does not bring a room back', async () => {
  const session = sessionFixture();
  await saveDraft(session, '쓰던 글');
  assert.equal(await readLastRoom(session), null);
});

test('no session storage, a failed read or a broken entry only means no room', async () => {
  assert.equal(await readLastRoom(undefined), null);
  await saveLastRoom(undefined, chat);
  await forgetLastRoom(undefined);
  await saveDraft(undefined, '쓰던 글');
  assert.equal(await readLastRoom({ get: async () => { throw new Error('gone'); } }), null);
  await saveLastRoom({ set: async () => { throw new Error('gone'); } }, chat);
  await forgetLastRoom({ remove: async () => { throw new Error('gone'); } });
  const session = sessionFixture();
  session.stored.room = { id: 4, title: null };
  assert.equal(await readLastRoom(session), null);
});

function resumeFixture({ room = chat, reopened = { status: 'open', error: null } } = {}) {
  const session = sessionFixture();
  if (room) session.stored.room = room;
  const calls = [];
  const connected = Promise.resolve();
  return { calls, connected, run: () => resume({
    session,
    connect: () => { calls.push('connect'); return connected; },
    reopen: async (last, ready) => { calls.push(['reopen', last.id, ready === connected]); return reopened; },
    leave: () => { calls.push('leave'); },
    keep: (last, code) => { calls.push(['keep', last.id, code]); },
  }) };
}

test('with no room to return to the panel only connects', async () => {
  const { calls, run } = resumeFixture({ room: null });
  await run();
  assert.deepEqual(calls, ['connect']);
});

test('the last room is reopened on the connection being made', async () => {
  const { calls, run } = resumeFixture();
  await run();
  assert.deepEqual(calls, ['connect', ['reopen', chat.id, true]]);
});

test('a room that cannot be reopened leaves the list showing', async () => {
  const { calls, run } = resumeFixture({ reopened: { status: 'error', error: 'ROOM_CHANGED' } });
  await run();
  assert.deepEqual(calls, ['connect', ['reopen', chat.id, true], 'leave']);
});

for (const code of ['ROOM_LIST_PENDING', 'HOST_BUSY']) {
  test(`a room held up by ${code} stays remembered with its text`, async () => {
    const { calls, run } = resumeFixture({ reopened: { status: 'error', error: code } });
    await run();
    assert.deepEqual(calls, ['connect', ['reopen', chat.id, true], ['keep', chat.id, code]]);
  });
}

test('the chosen list is the chats list unless open chats was picked', () => {
  const stored = new Map();
  const storage = { getItem: key => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, value) };
  assert.equal(readTab(storage), 'chats');
  saveTab(storage, 'openChats');
  assert.equal(readTab(storage), 'openChats');
  stored.set('sidechat.tab', 'friends');
  assert.equal(readTab(storage), 'chats');
  const blocked = () => { throw new Error('blocked'); };
  assert.equal(readTab({ getItem: blocked }), 'chats');
  assert.doesNotThrow(() => saveTab({ setItem: blocked }, 'openChats'));
});

test('the last list is kept in session storage, at most 300 rooms, and read back only when whole', async () => {
  const session = sessionFixture();
  const chats = Array.from({ length: 320 }, (_, index) => ({ id: `visible-s-${index}`, title: `합성 ${index}`, preview: '', time: null, unreadCount: 0, isSelf: false }));
  await saveCachedList(session, { tab: 'chats', chats, rowCount: 320 });
  const kept = await readCachedList(session);
  assert.equal(kept.tab, 'chats');
  assert.equal(kept.chats.length, 300);
  assert.equal(kept.rowCount, 320);
  await session.set({ list: { tab: 'chats', chats: 'broken' } });
  assert.equal(await readCachedList(session), null);
});

test('recent rooms are kept, six at most, sixty messages each, with only small photos', async () => {
  const session = sessionFixture();
  const big = 'data:image/jpeg;base64,' + 'A'.repeat(200_000);
  const small = 'data:image/jpeg;base64,AA==';
  for (let n = 0; n < 7; n++) {
    const messages = Array.from({ length: 70 }, (_, i) => ({ kind: i === 69 ? 'photo' : 'text', text: `글 ${i}`, imageId: i === 69 ? 'p' : i === 68 ? 'q' : null }));
    await saveCachedRoom(session, `room:${n}`, { messages, images: { p: { status: 'ready', url: small }, q: { status: 'ready', url: big } }, dates: {}, replies: {} }, n);
  }
  assert.equal(await readCachedRoom(session, 'room:0'), null, 'the oldest of seven goes');
  const kept = await readCachedRoom(session, 'room:6');
  assert.equal(kept.messages.length, 60);
  assert.ok(kept.images.p && !kept.images.q, 'a large photo is left to be captured again');
});
