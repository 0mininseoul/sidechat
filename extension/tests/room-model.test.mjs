import test from 'node:test';
import assert from 'node:assert/strict';
import { RoomModel, timesUnreadable } from '../src/room-model.mjs';
import { BridgeError } from '../src/protocol.mjs';

const settle = () => new Promise(resolve => setImmediate(resolve));
const message = (text, extra = {}) => ({ kind: 'text', mine: false, sender: '합성', time: '오후 3:00', text, unreadCount: 0,
  imageId: null, itemId: null, width: null, height: null, urls: [], ...extra });

function deferred() { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b; }); return { promise, resolve, reject }; }

function fakeTimers() {
  const timers = new Map(); let next = 0;
  return { setTimer: (cb, delay) => { timers.set(++next, { cb, delay }); return next; }, clearTimer: id => timers.delete(id),
    delays: () => [...timers.values()].map(t => t.delay), fire() { const due = [...timers.values()]; timers.clear(); due.forEach(t => t.cb()); } };
}

function fakeAdapter() {
  const calls = [];
  const queue = name => (...args) => { calls.push([name, ...args]); return adapter.next[name]?.shift()?.(...args) ?? Promise.resolve(adapter.defaults[name]?.(...args)); };
  const adapter = {
    calls, next: {},
    defaults: {
      openRoom: chat => ({ roomToken: `token-${chat.id}`, title: chat.title, members: 3, draft: '' }),
      readRoom: () => ({ messages: [message('a'), message('b')], atStart: false }),
      closeRoom: () => ({ closed: true }),
      sendText: () => ({ status: 'sent', draft: null }),
      stagePhoto: () => ({ stageId: `stage-${calls.length}` }),
      sendPhotos: () => ({ status: 'sent' }),
    },
  };
  for (const name of ['openRoom', 'readRoom', 'getImage', 'getDate', 'getReply', 'showInKakao', 'getLinkPreview', 'sendText', 'stagePhoto', 'sendPhotos', 'closeRoom', 'openCaptureSettings']) adapter[name] = queue(name);
  return adapter;
}

function setup() {
  const adapter = fakeAdapter();
  const timers = fakeTimers();
  const intervals = [];
  const holds = [];
  const listModel = { setListInterval: ms => intervals.push(ms), holdSync: held => holds.push(held) };
  const room = new RoomModel({ adapter, listModel, setTimer: timers.setTimer, clearTimer: timers.clearTimer });
  return { adapter, timers, intervals, holds, room };
}
const names = adapter => adapter.calls.map(call => call[0]);
const chatA = { id: 'visible-s-0', title: '합성 A', unreadCount: 0 };
const chatB = { id: 'visible-s-1', title: '합성 B', unreadCount: 0 };

test('text kept by the panel replaces what KakaoTalk holds, which sending still checks against', async () => {
  const { adapter, room } = setup();
  adapter.next.openRoom = [() => Promise.resolve({ roomToken: 'token-a', title: '합성 A', members: 3, draft: '카카오톡의 글' })];
  await room.open({ ...chatA, draft: '패널에서 쓰던 글' });
  assert.equal(room.state.draft, '패널에서 쓰던 글');
  await room.send();
  assert.deepEqual(adapter.calls.find(call => call[0] === 'sendText').slice(2), ['패널에서 쓰던 글', '카카오톡의 글']);
});

test('text erased in the panel does not come back from KakaoTalk', async () => {
  const { adapter, room } = setup();
  adapter.next.openRoom = [() => Promise.resolve({ roomToken: 'token-a', title: '합성 A', members: 3, draft: '카카오톡의 글' })];
  await room.open({ ...chatA, draft: '' });
  assert.equal(room.state.draft, '');
});

test('captures run one at a time so a click never waits behind a burst of them', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  const first = deferred();
  adapter.next.getImage = [() => first.promise];
  void room.ensureImage('a');
  void room.ensureImage('b');
  void room.ensureDate('c');
  await settle();
  assert.deepEqual(names(adapter).filter(name => ['getImage', 'getDate'].includes(name)), ['getImage']);
  await room.showInKakao('a');
  assert.ok(names(adapter).includes('showInKakao'));
  assert.equal(names(adapter).filter(name => name === 'getImage').length, 1);
  first.resolve({ mime: 'image/jpeg', base64: 'AA==', width: 1, height: 1 });
  await settle();
  assert.equal(room.state.images.a.status, 'ready');
  assert.deepEqual(names(adapter).filter(name => ['getImage', 'getDate'].includes(name)), ['getImage', 'getImage', 'getDate']);
});

test('a capture still waiting is dropped when the room closes', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  const first = deferred();
  adapter.next.getImage = [() => first.promise];
  void room.ensureImage('a');
  void room.ensureImage('b');
  await settle();
  await room.close();
  first.resolve({ mime: 'image/jpeg', base64: 'AA==', width: 1, height: 1 });
  await settle();
  assert.equal(names(adapter).filter(name => name === 'getImage').length, 1);
});

test('a failed capture does not stop the ones behind it', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  adapter.next.getImage = [() => Promise.reject(new BridgeError('CAPTURE_DENIED'))];
  await Promise.all([room.ensureImage('a'), room.ensureImage('b')]);
  assert.equal(room.state.images.a.status, 'error');
  assert.equal(names(adapter).filter(name => name === 'getImage').length, 2);
});

const picture = { mime: 'image/jpeg', base64: 'AA==', width: 1, height: 1 };

test('a capture waits while KakaoTalk is in use and goes on when the user comes back', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  adapter.next.getImage = [() => Promise.reject(new BridgeError('KAKAO_IN_USE')), () => Promise.resolve(picture)];
  const loading = room.ensureImage('a');
  await settle();
  assert.equal(room.state.images.a.status, 'loading');
  assert.equal(room.state.error, null);
  timers.fire();
  await loading;
  assert.equal(room.state.images.a.status, 'ready');
  assert.equal(names(adapter).filter(name => name === 'getImage').length, 2);
});

test('a date label waits for KakaoTalk the same way instead of giving up', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  adapter.next.getDate = [() => Promise.reject(new BridgeError('KAKAO_IN_USE')), () => Promise.resolve({ text: '2026년 11월 1일' })];
  const loading = room.ensureDate('d');
  await settle();
  assert.equal(room.state.dates.d.status, 'loading');
  timers.fire();
  await loading;
  assert.equal(room.state.dates.d.text, '2026년 11월 1일');
});

test('a capture waiting for KakaoTalk is dropped when the room closes', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  adapter.next.getImage = [() => Promise.reject(new BridgeError('KAKAO_IN_USE'))];
  void room.ensureImage('a');
  await settle();
  await room.close();
  timers.fire();
  await settle();
  assert.equal(names(adapter).filter(name => name === 'getImage').length, 1);
});

test('a room waits for the connection it is opened on', async () => {
  const { adapter, room } = setup();
  const ready = deferred();
  const opening = room.open(chatA, ready.promise);
  assert.equal(room.state.status, 'opening');
  assert.equal(room.state.title, chatA.title);
  await settle();
  assert.deepEqual(names(adapter), []);
  ready.resolve();
  await opening;
  assert.equal(room.state.status, 'open');
  assert.deepEqual(names(adapter), ['openRoom', 'readRoom']);
});

test('leaving while the connection is made opens nothing', async () => {
  const { adapter, room } = setup();
  const ready = deferred();
  const opening = room.open(chatA, ready.promise);
  await room.close();
  ready.resolve();
  await opening;
  assert.deepEqual(names(adapter), []);
  assert.equal(room.state.status, 'idle');
});

test('one slow read does not cost the room', async () => {
  const { adapter, room } = setup();
  adapter.next.openRoom = [() => Promise.reject(new BridgeError('AX_TIMEOUT'))];
  await room.open(chatA);
  assert.equal(room.state.status, 'open');
  assert.equal(room.state.error, null);
  assert.deepEqual(names(adapter), ['openRoom', 'openRoom', 'readRoom']);
});

test('a second slow read gives up on the room', async () => {
  const { adapter, room } = setup();
  const slow = () => Promise.reject(new BridgeError('AX_TIMEOUT'));
  adapter.next.openRoom = [slow, slow];
  await room.open(chatA);
  assert.equal(room.state.status, 'error');
  assert.equal(room.state.error, 'AX_TIMEOUT');
});

test('any other failure to open is not tried again', async () => {
  const { adapter, room } = setup();
  adapter.next.openRoom = [() => Promise.reject(new BridgeError('ROOM_CHANGED'))];
  await room.open(chatA);
  assert.equal(room.state.error, 'ROOM_CHANGED');
  assert.deepEqual(names(adapter), ['openRoom']);
});

test('opening prefills the Kakao draft', async () => {
  const { adapter, room } = setup();
  adapter.next.openRoom = [() => Promise.resolve({ roomToken: 'token-a', title: '합성 A', members: 3, draft: '쓰던 글' })];
  await room.open(chatA);
  assert.equal(room.state.draft, '쓰던 글');
  assert.equal(room.state.status, 'open');
  assert.deepEqual(adapter.calls[0], ['openRoom', chatA]);
  assert.deepEqual(room.state.messages.map(m => m.text), ['a', 'b']);
});

test('polls every 2 s and slows the list to 5 s while open', async () => {
  const { adapter, timers, intervals, room } = setup();
  await room.open(chatA);
  assert.deepEqual(intervals, [5000]);
  assert.deepEqual(timers.delays(), [2000]);
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a'), message('b'), message('c')], atStart: false })];
  timers.fire();
  await settle();
  assert.deepEqual(room.state.messages.map(m => m.text), ['a', 'b', 'c']);
  assert.deepEqual(timers.delays(), [2000]);
});

test('closing restores the list interval and writes the draft back', async () => {
  const { adapter, timers, intervals, room } = setup();
  await room.open(chatA);
  room.setDraft('보내지 않은 글');
  await room.close();
  assert.deepEqual(adapter.calls.at(-1), ['closeRoom', 'token-visible-s-0', '보내지 않은 글']);
  assert.deepEqual(intervals, [5000, 2000]);
  assert.deepEqual(timers.delays(), []);
  assert.equal(room.state.status, 'idle');
});

const mine = (text, extra = {}) => message(text, { mine: true, sender: null, ...extra });
const outbox = room => room.state.outbox.map(item => [item.text, item.status]);

test('a message leaves the input at once and waits at the bottom until KakaoTalk shows it', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  room.setDraft('안녕');
  const reply = deferred();
  adapter.next.sendText = [() => reply.promise];
  const sending = room.send();
  assert.equal(room.state.draft, '', 'the input is empty at once');
  assert.deepEqual(outbox(room), [['안녕', 'sending']]);
  reply.resolve({ status: 'sent', draft: null });
  await sending;
  assert.deepEqual(outbox(room), [['안녕', 'sent']]);
  assert.deepEqual(timers.delays(), [0], 'the room is read at once so the message shows');
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a'), message('b'), mine('안녕')], atStart: false })];
  timers.fire();
  await settle();
  assert.deepEqual(outbox(room), [], 'the waiting bubble goes once the room shows the message');
  assert.equal(room.state.messages.at(-1).text, '안녕');
});

test('the next message can be sent while one is on its way; they go in order, each once', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  const first = deferred();
  adapter.next.sendText = [() => first.promise];
  room.setDraft('하나');
  const one = room.send();
  room.setDraft('둘');
  const two = room.send();
  assert.deepEqual(outbox(room), [['하나', 'sending'], ['둘', 'sending']]);
  assert.equal(names(adapter).filter(n => n === 'sendText').length, 1, 'the second waits for the first');
  first.resolve({ status: 'sent', draft: null });
  await Promise.all([one, two]);
  assert.deepEqual(adapter.calls.filter(c => c[0] === 'sendText').map(c => c.slice(2)), [['하나', ''], ['둘', '']]);
  assert.deepEqual(outbox(room), [['하나', 'sent'], ['둘', 'sent']]);
});

test('draftChanged puts what KakaoTalk holds in the input and sends nothing more', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  const reply = deferred();
  adapter.next.sendText = [() => reply.promise];
  room.setDraft('내 글');
  const one = room.send();
  room.setDraft('다음 글');
  const two = room.send();
  reply.resolve({ status: 'draftChanged', draft: '카카오톡에서 바꾼 글' });
  await Promise.all([one, two]);
  assert.equal(names(adapter).filter(n => n === 'sendText').length, 1);
  assert.equal(room.state.draft, '카카오톡에서 바꾼 글');
  assert.equal(room.state.draftNotice, 'KAKAO_DRAFT_CHANGED');
  assert.deepEqual(outbox(room), [['다음 글', 'failed']], 'the message that was not sent is gone; the one after it is marked');
  assert.equal(room.state.outbox[0].error, 'KAKAO_DRAFT_CHANGED');
});

test('an unconfirmed message stays marked until the room shows it', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  room.setDraft('안녕');
  adapter.next.sendText = [() => Promise.resolve({ status: 'unconfirmed', draft: null })];
  await room.send();
  assert.deepEqual(outbox(room), [['안녕', 'unconfirmed']]);
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a'), mine('안녕')], atStart: false })];
  timers.fire();
  await settle();
  assert.deepEqual(outbox(room), []);
});

test('a failed send stays marked and its text comes back to an empty input', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  room.setDraft('안녕');
  adapter.next.sendText = [() => Promise.reject(new BridgeError('AX_TIMEOUT'))];
  await room.send();
  assert.deepEqual(outbox(room), [['안녕', 'failed']]);
  assert.equal(room.state.draft, '안녕');
  room.setDraft('안녕');
  await room.send();
  assert.deepEqual(outbox(room), [['안녕', 'sent']], 'sending again clears the old failure');
});

test('room reads and photo captures wait while a message is being sent', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  room.setDraft('안녕');
  const reply = deferred();
  adapter.next.sendText = [() => reply.promise];
  const sending = room.send();
  const reads = names(adapter).filter(n => n === 'readRoom').length;
  timers.fire();
  await settle();
  void room.ensureImage('img-1');
  await settle();
  assert.equal(names(adapter).filter(n => n === 'readRoom').length, reads, 'no read goes ahead of the send');
  assert.equal(names(adapter).includes('getImage'), false, 'no capture goes ahead of the send');
  reply.resolve({ status: 'sent', draft: null });
  await sending;
  await settle();
  assert.equal(names(adapter).includes('getImage'), true);
});

test('leaving a room while messages wait still sends them there, then closes its window', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  const first = deferred();
  adapter.next.sendText = [() => first.promise];
  room.setDraft('하나');
  void room.send();
  room.setDraft('둘');
  const both = room.send();
  await room.open(chatB);
  assert.equal(room.state.title, '합성 B');
  assert.equal(adapter.calls.some(c => c[0] === 'closeRoom'), false, 'the window stays until its messages are out');
  first.resolve({ status: 'sent', draft: null });
  await both;
  await settle();
  const forA = adapter.calls.filter(c => c[1] === 'token-visible-s-0' && ['sendText', 'closeRoom'].includes(c[0])).map(c => [c[0], c[2]]);
  assert.deepEqual(forA, [['sendText', '하나'], ['sendText', '둘'], ['closeRoom', '']]);
  assert.deepEqual(room.state.outbox, []);
});

test('a send started in room A updates only room A after switching to room B', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  room.setDraft('A에 보낼 글');
  const reply = deferred();
  adapter.next.sendText = [() => reply.promise];
  const sending = room.send();
  await room.open(chatB);
  room.setDraft('B에서 쓰는 글');
  reply.resolve({ status: 'draftChanged', draft: 'A의 바뀐 글' });
  await sending;
  assert.equal(room.state.title, '합성 B');
  assert.equal(room.state.draft, 'B에서 쓰는 글');
  assert.deepEqual(room.state.outbox, []);
  assert.deepEqual(adapter.calls.find(c => c[0] === 'sendText').slice(0, 2), ['sendText', 'token-visible-s-0']);
});

test('ROOM_UNAVAILABLE stops polling and disables send', async () => {
  const { adapter, timers, room } = setup();
  await room.open(chatA);
  adapter.next.readRoom = [() => Promise.reject(new BridgeError('ROOM_UNAVAILABLE'))];
  timers.fire();
  await settle();
  assert.equal(room.state.error, 'ROOM_UNAVAILABLE');
  assert.equal(room.state.canSend, false);
  assert.deepEqual(timers.delays(), []);
  room.setDraft('글');
  await room.send();
  assert.equal(names(adapter).includes('sendText'), false);
});

test('attach rejects non-images and files over 20MB with a reason', async () => {
  const { room } = setup();
  await room.open(chatA);
  room.attach([new Blob(['x'], { type: 'application/pdf' })]);
  assert.equal(room.state.attachError, 'type');
  room.attach([{ type: 'image/png', size: 20 * 1024 * 1024 + 1, name: 'big.png' }]);
  assert.equal(room.state.attachError, 'size');
  room.attach(Array.from({ length: 11 }, (_, i) => ({ type: 'image/jpeg', size: 10, name: `${i}.jpg` })));
  assert.equal(room.state.attachError, 'count');
  assert.equal(room.state.attachments.length, 10);
  room.removeAttachment(room.state.attachments[0].id);
  assert.equal(room.state.attachments.length, 9);
});

test('photos are sent before text', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  room.attach([{ type: 'image/png', size: 10, name: 'a.png' }, { type: 'image/jpeg', size: 10, name: 'b.jpg' }, { type: 'text/plain', size: 1, name: 'c.txt' }]);
  assert.equal(room.state.attachError, 'type');
  room.setDraft('사진 설명');
  await room.send();
  assert.deepEqual(names(adapter).filter(n => ['stagePhoto', 'sendPhotos', 'sendText'].includes(n)), ['stagePhoto', 'stagePhoto', 'sendPhotos', 'sendText']);
  assert.equal(room.state.attachments.length, 0);
  assert.equal(room.state.attachError, null);
  assert.deepEqual(room.state.outbox.map(item => [item.text, item.photoCount, item.status]), [['사진 설명', 2, 'sent']]);
});

test('loadOlder prepends via mergeThread and stops at the start', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('y'), message('z'), message('a')], atStart: true })];
  await room.loadOlder();
  assert.deepEqual(room.state.messages.map(m => m.text), ['y', 'z', 'a', 'b']);
  assert.equal(room.state.atStart, true);
  const before = adapter.calls.length;
  await room.loadOlder();
  assert.equal(adapter.calls.length, before);
  assert.deepEqual(adapter.calls.filter(c => c[0] === 'readRoom').at(-1), ['readRoom', 'token-visible-s-0', 'older']);
});

test('first unread index comes from the unread count at open, top when larger', async () => {
  const { adapter, room } = setup();
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a'), message('b'), message('c')], atStart: false })];
  await room.open({ ...chatA, unreadCount: 2 });
  assert.equal(room.state.firstUnreadIndex, 1);
  await room.open({ ...chatB, unreadCount: 9 });
  assert.equal(room.state.firstUnreadIndex, 0);
  await room.open({ ...chatA, unreadCount: 0 });
  assert.equal(room.state.firstUnreadIndex, -1);
});

test('opening another room closes the previous Sidechat-opened room', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  room.setDraft('A 초안');
  await room.open(chatB);
  const closeIndex = names(adapter).indexOf('closeRoom');
  const openB = names(adapter).lastIndexOf('openRoom');
  assert.deepEqual(adapter.calls[closeIndex], ['closeRoom', 'token-visible-s-0', 'A 초안']);
  assert.ok(closeIndex < openB);
  assert.equal(room.state.draft, '');
});

test('images and link previews load once and fall back on failure', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  adapter.next.getImage = [() => Promise.resolve({ mime: 'image/jpeg', base64: 'QUJD', width: 2, height: 2 })];
  await room.ensureImage('img-1');
  await room.ensureImage('img-1');
  assert.equal(room.state.images['img-1'].url, 'data:image/jpeg;base64,QUJD');
  assert.equal(names(adapter).filter(n => n === 'getImage').length, 1);
  adapter.next.getLinkPreview = [() => Promise.reject(new BridgeError('LINK_SKIPPED'))];
  await room.ensurePreview('https://a.example/x?token=1');
  assert.equal(room.state.previews['https://a.example/x?token=1'].status, 'fallback');
});

test('a photo that failed for a passing reason is tried once more on its own, then only when asked', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  const fail = () => Promise.reject(new BridgeError('CAPTURE_FAILED'));
  adapter.next.getImage = [fail, fail, () => Promise.resolve({ mime: 'image/jpeg', base64: 'QUJD', width: 2, height: 2 })];
  await room.ensureImage('img-2');
  assert.equal(room.state.images['img-2'].status, 'error');
  timers.fire();
  await settle();
  assert.equal(names(adapter).filter(n => n === 'getImage').length, 2, 'the second try runs by itself');
  timers.fire();
  await room.ensureImage('img-2');
  assert.equal(names(adapter).filter(n => n === 'getImage').length, 2, 'no third try unless asked');
  await room.ensureImage('img-2', true);
  assert.equal(room.state.images['img-2'].status, 'ready');
});

test('a photo is not tried again on its own when the reason says it cannot help', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  adapter.next.getImage = [() => Promise.reject(new BridgeError('IMAGE_UNAVAILABLE'))];
  await room.ensureImage('img-3');
  timers.fire();
  await room.ensureImage('img-3');
  assert.equal(names(adapter).filter(n => n === 'getImage').length, 1);
});

test('a photo scrolled out of view before its turn is not captured until it shows again', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  const first = deferred();
  adapter.next.getImage = [() => first.promise, () => Promise.resolve(picture)];
  let inView = true;
  void room.ensureImage('a');
  const waiting = room.ensureImage('b', false, () => inView);
  await settle();
  inView = false;
  first.resolve(picture);
  await waiting;
  assert.equal(names(adapter).filter(n => n === 'getImage').length, 1);
  assert.equal(room.state.images.b, undefined, 'it can be asked for again');
  inView = true;
  await room.ensureImage('b', false, () => inView);
  assert.equal(room.state.images.b.status, 'ready');
});

test('photo results are kept as counts and codes across rooms', async () => {
  let clock = 0;
  const adapter = fakeAdapter();
  const timers = fakeTimers();
  const room = new RoomModel({ adapter, setTimer: timers.setTimer, clearTimer: timers.clearTimer, now: () => clock });
  await room.open(chatA);
  adapter.next.getImage = [() => { clock += 5400; return Promise.resolve(picture); }, () => Promise.reject(new BridgeError('CAPTURE_NO_WINDOW'))];
  await room.ensureImage('a');
  await room.ensureImage('b');
  await room.close();
  assert.deepEqual(room.photoStats, { ok: 1, failures: { CAPTURE_NO_WINDOW: 1 }, slowestMs: 5400 });
});

test('date labels load once per divider and fall back to a plain line on failure', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  adapter.next.getDate = [() => Promise.resolve({ text: '2026년 10월 30일 목요일' }), () => Promise.reject(new BridgeError('CAPTURE_FAILED'))];
  await room.ensureDate('date-1');
  await room.ensureDate('date-1');
  assert.equal(room.state.dates['date-1'].text, '2026년 10월 30일 목요일');
  await room.ensureDate('date-2');
  assert.equal(room.state.dates['date-2'].status, 'fallback');
  assert.equal(names(adapter).filter(n => n === 'getDate').length, 2);
});

test('a room shows as loading from the click until its first read arrives', async () => {
  const { adapter, room } = setup();
  const read = deferred();
  adapter.next.readRoom = [() => read.promise];
  assert.equal(room.state.loading, false);
  const opening = room.open(chatA);
  assert.equal(room.state.loading, true, 'loading starts with the click');
  await settle();
  assert.equal(room.state.status, 'open');
  assert.equal(room.state.loading, true, 'still loading while the first read runs');
  read.resolve({ messages: [message('a')], atStart: false });
  await opening;
  assert.equal(room.state.loading, false);
});

test('a failed open stops the loading state', async () => {
  const { adapter, room } = setup();
  adapter.next.openRoom = [() => Promise.reject(new BridgeError('ROOM_CHANGED'))];
  await room.open(chatA);
  assert.equal(room.state.loading, false);
  assert.equal(room.state.error, 'ROOM_CHANGED');
});

test('asking for the Screen Recording settings opens them once and shows what to do next', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  assert.equal(room.state.captureHelp, false);
  await room.openCaptureSettings();
  assert.equal(names(adapter).filter(name => name === 'openCaptureSettings').length, 1);
  assert.equal(room.state.captureHelp, true);
});

test('an open room holds the list sync until the room closes', async () => {
  const { holds, room } = setup();
  await room.open(chatA);
  assert.deepEqual(holds, [true]);
  await room.close();
  assert.deepEqual(holds, [true, false]);
});

test('times are unreadable only when no message shows one', () => {
  assert.equal(timesUnreadable([]), false);
  assert.equal(timesUnreadable([message('a', { kind: 'date', time: null }), message('b', { kind: 'system', time: null }), message('c', { kind: 'unknown', time: null })]), false);
  assert.equal(timesUnreadable([message('a', { time: null }), message('b')]), false);
  assert.equal(timesUnreadable([message('a', { time: null }), message('b', { kind: 'photo', time: null })]), true);
});

test('a room whose times cannot be read says so and does not send, until a time can be read', async () => {
  const { adapter, room, timers } = setup();
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a', { time: null })], atStart: false }), () => Promise.resolve({ messages: [message('a', { time: null })], atStart: false })];
  await room.open(chatA);
  assert.equal(room.state.error, 'TIME_FORMAT_UNSUPPORTED');
  assert.equal(room.state.canSend, false);
  timers.fire();
  await settle();
  assert.equal(room.state.error, 'TIME_FORMAT_UNSUPPORTED');
  assert.equal(room.state.canSend, false);
  timers.fire();
  await settle();
  assert.equal(room.state.error, null);
  assert.equal(room.state.canSend, true);
});

test('a window that stopped being the room ends the room and keeps the text', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  room.setDraft('보낼 글');
  adapter.next.sendText = [() => Promise.reject(new BridgeError('ROOM_MISMATCH'))];
  await room.send();
  assert.equal(room.state.error, 'ROOM_MISMATCH');
  assert.equal(room.state.canSend, false);
  assert.equal(room.state.draft, '보낼 글');
  assert.equal(room.state.outbox[0].status, 'failed');
});

test('a read still under way when the room stops cannot open sending again', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  const read = deferred();
  adapter.next.readRoom = [() => read.promise];
  timers.fire();
  await settle();
  room.setDraft('보낼 글');
  adapter.next.sendText = [() => Promise.reject(new BridgeError('ROOM_MISMATCH'))];
  await room.send();
  read.resolve({ messages: [message('a'), message('b')], atStart: false });
  await settle();
  assert.equal(room.state.canSend, false);
  assert.equal(room.state.error, 'ROOM_MISMATCH');
});

test('pressing try again captures the photo even if the view has not reported it', async () => {
  const { adapter, room } = setup();
  await room.open(chatA);
  adapter.next.getImage = [() => Promise.reject(new BridgeError('IMAGE_UNAVAILABLE')), () => Promise.resolve(picture)];
  await room.ensureImage('a');
  await room.ensureImage('a', true, () => false);
  assert.equal(room.state.images.a.status, 'ready');
});

test('a reply reads whom it answers once, tries once more, and says so plainly when it cannot', async () => {
  const { adapter, room, timers } = setup();
  await room.open(chatA);
  adapter.next.getReply = [() => Promise.resolve({ to: '합성', quote: '인용한 글' }), () => Promise.reject(new BridgeError('CAPTURE_FAILED')),
    () => Promise.reject(new BridgeError('CAPTURE_FAILED'))];
  await room.ensureReply('r1');
  await room.ensureReply('r1');
  await room.ensureReply('r2');
  assert.deepEqual(room.state.replies.r1, { status: 'ready', to: '합성', quote: '인용한 글' });
  assert.equal(room.state.replies.r2.status, 'fallback');
  timers.fire();
  await settle();
  assert.equal(room.state.replies.r2.status, 'fallback');
  timers.fire();
  await settle();
  assert.equal(names(adapter).filter(name => name === 'getReply').length, 3, 'one more try, then no more');
});

test('a message sent shows at once with the time it was sent, in the room\'s clock', async () => {
  const { adapter } = setup();
  const at = (hour, minute) => new Date(2026, 10, 18, hour, minute).getTime();
  for (const [shown, now, expected] of [['오후 3:00', at(19, 1), '오후 7:01'], ['오전 9:00', at(0, 5), '오전 12:05'], ['14:05', at(9, 7), '9:07'], ['14:05', at(19, 1), '19:01']]) {
    const room = new RoomModel({ adapter, listModel: { setListInterval() {}, holdSync() {} }, setTimer: () => 0, clearTimer() {}, now: () => now });
    adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a', { time: shown })], atStart: false })];
    await room.open(chatA);
    room.setDraft('안녕');
    adapter.next.sendText = [() => new Promise(() => {})];
    void room.send();
    assert.equal(room.state.outbox[0].time, expected, shown);
  }
});

test('a room opened before shows what it showed at once; the first read replaces it, and nothing stale is captured', async () => {
  const { adapter, room } = setup();
  const kept = { messages: [message('지난 글'), message(null, { kind: 'photo', imageId: 'old-1', text: null })], images: { 'old-1': { status: 'ready', url: 'data:image/jpeg;base64,AA==', width: 1, height: 1 } }, dates: {}, replies: {} };
  const read = deferred();
  adapter.next.readRoom = [() => read.promise];
  const opening = room.open(chatA, undefined, kept);
  assert.deepEqual(room.state.messages.map(m => m.text), ['지난 글', null], 'shown before KakaoTalk answers');
  assert.equal(room.state.kept, true);
  assert.equal(room.state.images['old-1'].status, 'ready');
  await settle();
  await room.ensureImage('old-1', true);
  await room.ensureReply('old-r');
  assert.ok(!names(adapter).includes('getImage') && !names(adapter).includes('getReply'), 'kept ids belong to an earlier connection');
  assert.equal(room.state.canSend, false, 'sending waits for what KakaoTalk shows now');
  room.setDraft('먼저 쓴 글');
  read.resolve({ messages: [message('새 글')], atStart: false });
  await opening;
  assert.deepEqual(room.state.messages.map(m => m.text), ['새 글']);
  assert.equal(room.state.kept, false);
  assert.equal(room.state.draft, '먼저 쓴 글', 'what was written meanwhile stays');
  assert.equal(room.state.canSend, true);
});

test('a tap on a quote finds the original among the messages read, without reading KakaoTalk again', async () => {
  const { adapter, room } = setup();
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('원래 글입니다'), message('답', { replyId: 'r1' })], atStart: false })];
  await room.open(chatA);
  adapter.next.getReply = [() => Promise.resolve({ to: '합성', quote: '원래 글입니다' })];
  await room.ensureReply('r1');
  const reads = names(adapter).filter(name => name === 'readRoom').length;
  assert.equal(await room.findQuoted('r1'), 0);
  assert.equal(names(adapter).filter(name => name === 'readRoom').length, reads);
  assert.equal(room.state.replyJump, null);
});

test('an original further up is found by reading older pages', async () => {
  const { adapter, room } = setup();
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a'), message('답', { replyId: 'r1' })], atStart: false })];
  await room.open(chatA);
  adapter.next.getReply = [() => Promise.resolve({ to: '합성', quote: '한참 전의 글' })];
  await room.ensureReply('r1');
  adapter.next.readRoom = [
    () => Promise.resolve({ messages: [message('y'), message('a')], atStart: false }),
    () => Promise.resolve({ messages: [message('한참 전의 글'), message('x'), message('y')], atStart: false }),
  ];
  assert.equal(await room.findQuoted('r1'), 0);
  assert.deepEqual(room.state.messages.map(m => m.text), ['한참 전의 글', 'x', 'y', 'a', '답']);
});

test('an original not found says so for a moment, after a few pages at most', async () => {
  const { adapter, room, timers } = setup();
  adapter.next.readRoom = [() => Promise.resolve({ messages: [message('a'), message('답', { replyId: 'r1' })], atStart: false })];
  await room.open(chatA);
  adapter.next.getReply = [() => Promise.resolve({ to: '합성', quote: '없는 글입니다' })];
  await room.ensureReply('r1');
  let page = 0;
  adapter.defaults.readRoom = (token, where) => where === 'older' ? { messages: [message(`p${++page}`), message(page === 1 ? 'a' : `p${page - 1}`)], atStart: false } : { messages: [message('a'), message('답', { replyId: 'r1' })], atStart: false };
  assert.equal(await room.findQuoted('r1'), -1);
  assert.equal(page, 8, 'eight older pages at most');
  assert.deepEqual(room.state.replyJump, { replyId: 'r1', status: 'missing' });
  timers.fire();
  assert.equal(room.state.replyJump, null);
});

test('a quote not read yet is not looked for', async () => {
  const { room } = setup();
  await room.open(chatA);
  assert.equal(await room.findQuoted('r9'), -1);
  assert.equal(room.state.replyJump, null);
});
