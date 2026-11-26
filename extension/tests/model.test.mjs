import test from 'node:test';
import assert from 'node:assert/strict';
import { NativeBridge } from '../src/bridge.mjs';
import { SidechatModel } from '../src/model.mjs';
import { offlineMockChats } from '../src/mock-data.mjs';
import { portFixture } from './helpers.mjs';

function fakeTimers() {
  const timers = new Map();
  let next = 0;
  return {
    setTimer: (callback, delay) => { timers.set(++next, { callback, delay }); return next; },
    clearTimer: id => { timers.delete(id); },
    delays: () => [...timers.values()].map(timer => timer.delay),
    fire() {
      const due = [...timers.values()];
      timers.clear();
      for (const timer of due) timer.callback();
    },
  };
}

function setup() {
  const port = portFixture();
  const timers = fakeTimers();
  let connections = 0;
  const bridge = new NativeBridge({ connectNative: () => { connections++; return port; } });
  const model = new SidechatModel({ bridge, setTimer: timers.setTimer, clearTimer: timers.clearTimer, liveIntervalMs: 2000, sampleChats: offlineMockChats });
  return { model, port, timers, connections: () => connections };
}

const settle = () => new Promise(resolve => setImmediate(resolve));
const hello = id => ({ version: 1, id, ok: true, data: { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'], hostVersion: '0.1.2', minExtensionVersion: '0.0.0' } });
const list = (id, source = 'kakao-visible') => ({ version: 1, id, ok: true, data: {
  source, observedAt: '2026-10-27T11:00:00Z', partial: true, firstRow: 0, rowCount: 1,
  chats: [{ id: source === 'mock' ? 'mock-1' : 'visible-1', title: '합성 테스트', preview: '시험용 미리보기', time: null, unreadCount: null, isSelf: false }],
} });
const visible = (id, rooms) => ({ version: 1, id, ok: true, data: {
  source: 'kakao-visible', observedAt: '2026-10-29T11:00:00Z', partial: true, firstRow: 0, rowCount: rooms.length,
  chats: rooms.map(([title, preview], index) => ({ id: `visible-s-${index}`, title, preview, time: null, unreadCount: 0, isSelf: false })),
} });
const syncHello = id => ({ version: 1, id, ok: true, data: { readOnly: false, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'openRoom', 'getChatPage'], hostVersion: '0.1.2', minExtensionVersion: '0.0.0' } });
const rows = (id, titles, { firstRow = 0, rowCount = 100, nextRow } = {}) => ({ version: 1, id, ok: true, data: {
  source: 'kakao-visible', observedAt: '2026-10-31T11:00:00Z', partial: true, firstRow, rowCount, ...(nextRow === undefined ? {} : { nextRow }),
  chats: titles.map((title, index) => ({ id: `visible-s-${firstRow + index}`, title, preview: null, time: null, unreadCount: 0, isSelf: false })),
} });
const names = (prefix, count) => Array.from({ length: count }, (_, index) => `${prefix}${index}`);
const failure = (id, code) => ({ version: 1, id, ok: false, error: { code, message: 'Synthetic failure.' } });
const commands = port => port.sent.map(message => message.command);

async function connectVisible() {
  const context = setup();
  context.model.setSource('kakao-visible');
  const connecting = context.model.connect();
  context.port.receive(hello('sidechat-1'));
  await connecting;
  return context;
}

test('starts with an offline synthetic preview without contacting any host', () => {
  const { model, connections } = setup();
  assert.equal(model.state.source, 'mock');
  assert.equal(model.state.chats.length, 3);
  assert.equal(model.state.selectedId, 'mock-1');
  assert.equal(model.state.connection, 'offline');
  assert.equal(connections(), 0);
  model.dispose();
});

test('switching to visible mode clears samples and never reads the official app', () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  assert.deepEqual(model.state.chats, []);
  assert.equal(model.state.selectedId, null);
  assert.deepEqual(port.sent, []);
  model.dispose();
});

test('connecting in visible mode starts reading the visible list right away', async () => {
  const { model, port, timers } = await connectVisible();
  assert.equal(model.state.connection, 'connected');
  assert.deepEqual(timers.delays(), [0]);
  timers.fire();
  assert.deepEqual(commands(port), ['hello', 'getVisibleChats']);
  port.receive(list('sidechat-2'));
  await settle();
  assert.equal(model.state.chats[0].preview, '시험용 미리보기');
  model.dispose();
});

test('an explicit read still works and takes over the live schedule', async () => {
  const { model, port, timers } = await connectVisible();
  const reading = model.refresh();
  assert.deepEqual(timers.delays(), []);
  assert.deepEqual(commands(port), ['hello', 'getVisibleChats']);
  port.receive(list('sidechat-2'));
  await reading;
  assert.equal(model.state.chats[0].preview, '시험용 미리보기');
  assert.deepEqual(timers.delays(), [2000]);
  model.dispose();
});

test('visible mode keeps re-reading on an interval without blanking the list', async () => {
  const { model, port, timers } = await connectVisible();
  timers.fire();
  port.receive(visible('sidechat-2', [['합성 방', '첫 미리보기']]));
  await settle();
  assert.deepEqual(timers.delays(), [2000]);
  timers.fire();
  assert.deepEqual(commands(port), ['hello', 'getVisibleChats', 'getVisibleChats']);
  assert.equal(model.state.chats.length, 1);
  assert.equal(model.state.loading, false);
  port.receive(visible('sidechat-3', [['합성 방', '새 미리보기']]));
  await settle();
  assert.equal(model.state.chats[0].preview, '새 미리보기');
  assert.deepEqual(timers.delays(), [2000]);
  model.dispose();
});

test('a live update keeps the selected room even when it moves in the list', async () => {
  const { model, port, timers } = await connectVisible();
  timers.fire();
  port.receive(visible('sidechat-2', [['합성 A', '가'], ['합성 B', '나']]));
  await settle();
  model.select('visible-s-1');
  timers.fire();
  port.receive(visible('sidechat-3', [['합성 B', '새 메시지'], ['합성 A', '가']]));
  await settle();
  assert.equal(model.state.selectedId, 'visible-s-0');
  assert.equal(model.state.chats.find(chat => chat.id === model.state.selectedId).title, '합성 B');
  model.dispose();
});

test('a host read error keeps polling so the list comes back by itself', async () => {
  const { model, port, timers } = await connectVisible();
  timers.fire();
  port.receive(failure('sidechat-2', 'WINDOW_UNAVAILABLE'));
  await settle();
  assert.equal(model.state.error, 'WINDOW_UNAVAILABLE');
  assert.equal(model.state.connection, 'connected');
  assert.deepEqual(timers.delays(), [2000]);
  timers.fire();
  port.receive(visible('sidechat-3', [['합성 방', '다시 보임']]));
  await settle();
  assert.equal(model.state.error, null);
  assert.equal(model.state.chats[0].preview, '다시 보임');
  model.dispose();
});

test('live reads stop after disconnecting, switching sources or closing the panel', async () => {
  const stops = [model => model.disconnect(), model => model.setSource('mock'), model => model.dispose(), (model, port) => port.terminate()];
  for (const stop of stops) {
    const { model, port, timers } = await connectVisible();
    stop(model, port);
    assert.deepEqual(timers.delays(), []);
    timers.fire();
    assert.deepEqual(commands(port), ['hello']);
    model.dispose();
  }
});

test('pausing while hidden stops polling and resuming reads at once', async () => {
  const { model, port, timers } = await connectVisible();
  timers.fire();
  port.receive(visible('sidechat-2', [['합성 방', '가']]));
  await settle();
  model.setActive(false);
  assert.deepEqual(timers.delays(), []);
  model.setActive(true);
  assert.deepEqual(timers.delays(), [0]);
  timers.fire();
  assert.deepEqual(commands(port), ['hello', 'getVisibleChats', 'getVisibleChats']);
  model.dispose();
});

test('sample mode never schedules live reads', async () => {
  const { model, port, timers } = setup();
  const connecting = model.connect();
  port.receive(hello('sidechat-1'));
  await settle();
  port.receive(list('sidechat-2', 'mock'));
  await connecting;
  assert.deepEqual(timers.delays(), []);
  model.dispose();
});

test('an explicit sample connection fetches only hello and mock data', async () => {
  const { model, port } = setup();
  const connecting = model.connect();
  port.receive(hello('sidechat-1'));
  await settle();
  assert.deepEqual(port.sent.map(message => message.command), ['hello', 'getMockChats']);
  port.receive(list('sidechat-2', 'mock'));
  await connecting;
  assert.equal(model.state.listOrigin, 'host');
  assert.equal(model.state.source, 'mock');
  model.dispose();
});

test('selecting a visible row stays local and never requests a conversation body', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(hello('sidechat-1'));
  await connecting;
  const reading = model.refresh();
  port.receive(list('sidechat-2'));
  await reading;
  const commandsBefore = port.sent.length;
  model.select('visible-1');
  assert.equal(model.state.selectedId, 'visible-1');
  assert.equal(port.sent.length, commandsBefore);
  model.dispose();
});

test('switching sources during a read discards the late response and prior selection', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(hello('sidechat-1'));
  await connecting;
  const reading = model.refresh();
  model.setSource('mock');
  port.receive(list('sidechat-2'));
  await reading;
  assert.deepEqual(model.state.chats, []);
  assert.equal(model.state.selectedId, null);
  assert.equal(model.state.source, 'mock');
  assert.equal(model.state.error, null);
  model.dispose();
});

test('native disconnect clears visible text and a late reply cannot repopulate it', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(hello('sidechat-1'));
  await connecting;
  const reading = model.refresh();
  port.terminate();
  port.receive(list('sidechat-2'));
  await reading;
  assert.deepEqual(model.state.chats, []);
  assert.equal(model.state.selectedId, null);
  assert.equal(model.state.connection, 'offline');
  model.dispose();
});

test('closing the panel clears all data and stops pending requests', async () => {
  const { model, port } = setup();
  const connecting = model.connect();
  model.dispose();
  port.receive(hello('sidechat-1'));
  await connecting;
  assert.deepEqual(model.state.chats, []);
  assert.equal(model.state.selectedId, null);
  assert.equal(model.state.connection, 'offline');
  assert.equal(port.closed, true);
});

test('a rejected handshake closes its port so a manual reconnect can succeed', async () => {
  const first = portFixture();
  const second = portFixture();
  let connections = 0;
  const bridge = new NativeBridge({ connectNative: () => ++connections === 1 ? first : second });
  const model = new SidechatModel({ bridge, sampleChats: offlineMockChats });
  model.setSource('kakao-visible');
  const failed = model.connect();
  first.receive({ version: 1, id: 'sidechat-1', ok: false, error: { code: 'ORIGIN_DENIED', message: 'Origin denied.' } });
  await failed;
  assert.equal(first.closed, true);
  assert.equal(model.state.connection, 'offline');
  const reconnecting = model.connect();
  second.receive(hello('sidechat-2'));
  await reconnecting;
  assert.equal(model.state.connection, 'connected');
  assert.equal(model.state.error, null);
  model.dispose();
});

test('changing modes during a handshake cancels it and leaves no pending connection', async () => {
  const { model, port } = setup();
  const connecting = model.connect();
  model.setSource('kakao-visible');
  port.receive(hello('sidechat-1'));
  await connecting;
  assert.equal(port.closed, true);
  assert.equal(model.state.connection, 'offline');
  assert.deepEqual(model.state.chats, []);
  assert.deepEqual(port.sent.map(message => message.command), ['hello']);
  model.dispose();
});

test('setListInterval changes the delay of the next live read', async () => {
  const { model, port, timers } = await connectVisible();
  model.setListInterval(5000);
  timers.fire();
  port.receive(list('sidechat-2'));
  await settle();
  assert.deepEqual(timers.delays(), [5000]);
  model.setListInterval(2000);
  timers.fire();
  port.receive(list('sidechat-3'));
  await settle();
  assert.deepEqual(timers.delays(), [2000]);
  model.dispose();
});

test('connect keeps the host capabilities so the view can gate room features', async () => {
  const { model } = await connectVisible();
  assert.deepEqual(model.state.capabilities, ['hello', 'getMockChats', 'getVisibleChats']);
  model.disconnect();
  assert.deepEqual(model.state.capabilities, []);
  model.dispose();
});

async function connectSync() {
  const context = setup();
  context.model.setSource('kakao-visible');
  const connecting = context.model.connect();
  context.port.receive(syncHello('sidechat-1'));
  await connecting;
  return context;
}

// Fires the waiting timer and answers the request it sends.
async function step({ port, timers }, answer) {
  timers.fire();
  await settle();
  const request = port.sent.at(-1);
  port.receive(answer(request.id));
  await settle();
  return request;
}

test('the first page is 30 rooms in two requests of at most 20, then KakaoTalk is put back at once', async () => {
  const context = await connectSync();
  const first = await step(context, id => rows(id, names('가', 20), { rowCount: 100, nextRow: 20 }));
  assert.equal(first.command, 'getChatPage');
  assert.deepEqual(first.params, { offset: 0, limit: 20 });
  assert.equal(context.model.state.chats.length, 20, 'the first rooms show at once');
  assert.ok(context.timers.delays()[0] < 200);
  const second = await step(context, id => rows(id, names('나', 10), { firstRow: 20, rowCount: 100, nextRow: 30 }));
  assert.deepEqual(second.params, { offset: 20, limit: 10 });
  assert.equal(context.model.state.chats.length, 30);
  assert.equal(context.model.state.synced, false);
  assert.equal(context.model.state.paging, false);
  assert.equal(context.model.state.rowCount, 100);
  assert.deepEqual(context.timers.delays(), [0], 'a read of the top follows at once so the host scrolls KakaoTalk back up');
  const top = await step(context, id => rows(id, names('가', 15), { rowCount: 100 }));
  assert.equal(top.command, 'getVisibleChats');
  assert.equal(context.model.state.chats.length, 30);
  assert.deepEqual(context.timers.delays(), [2000]);
  await step(context, id => rows(id, names('가', 15), { rowCount: 100 }));
  assert.equal(commands(context.port).filter(command => command === 'getChatPage').length, 2, 'nothing more is read until asked');
});

async function firstPage(context, rowCount = 100) {
  await step(context, id => rows(id, names('가', 20), { rowCount, nextRow: 20 }));
  await step(context, id => rows(id, names('나', 10), { firstRow: 20, rowCount, nextRow: 30 }));
  await step(context, id => rows(id, names('가', 15), { rowCount }));
}

test('coming near the end of the list asks for the next 30 rooms once', async () => {
  const context = await connectSync();
  await firstPage(context);
  context.model.loadMore();
  context.model.loadMore();
  assert.equal(context.model.state.paging, true);
  assert.deepEqual(context.timers.delays(), [0]);
  const next = await step(context, id => rows(id, names('다', 20), { firstRow: 30, rowCount: 100, nextRow: 50 }));
  assert.deepEqual(next.params, { offset: 30, limit: 20 });
  const rest = await step(context, id => rows(id, names('라', 10), { firstRow: 50, rowCount: 100, nextRow: 60 }));
  assert.deepEqual(rest.params, { offset: 50, limit: 10 });
  assert.equal(context.model.state.chats.length, 60);
  assert.equal(context.model.state.paging, false);
  const top = await step(context, id => rows(id, names('가', 15), { rowCount: 100 }));
  assert.equal(top.command, 'getVisibleChats');
});

test('asking for more while the first page is on its way asks for nothing beyond it', async () => {
  const context = await connectSync();
  context.timers.fire();
  await settle();
  context.model.loadMore();
  assert.deepEqual(context.timers.delays(), [], 'no second read starts beside the one under way');
  context.port.receive(rows(context.port.sent.at(-1).id, names('가', 20), { rowCount: 100, nextRow: 20 }));
  await settle();
  await step(context, id => rows(id, names('나', 10), { firstRow: 20, rowCount: 100, nextRow: 30 }));
  const top = await step(context, id => rows(id, names('가', 15), { rowCount: 100 }));
  assert.equal(top.command, 'getVisibleChats');
});

test('reading the whole list goes page after page, then puts KakaoTalk back once', async () => {
  const context = await connectSync();
  await firstPage(context, 75);
  context.model.loadAll();
  assert.equal(context.model.state.paging, true);
  const second = await step(context, id => rows(id, names('다', 20), { firstRow: 30, rowCount: 75, nextRow: 50 }));
  assert.deepEqual(second.params, { offset: 30, limit: 20 });
  assert.ok(context.timers.delays()[0] < 200, 'the next request follows quickly');
  await step(context, id => rows(id, names('라', 20), { firstRow: 50, rowCount: 75, nextRow: 70 }));
  const last = await step(context, id => rows(id, names('마', 5), { firstRow: 70, rowCount: 75, nextRow: 75 }));
  assert.deepEqual(last.params, { offset: 70, limit: 20 });
  assert.equal(context.model.state.synced, true);
  assert.equal(context.model.state.chats.length, 75);
  assert.deepEqual(context.timers.delays(), [0]);
  const top = await step(context, id => rows(id, names('가', 15), { rowCount: 75 }));
  assert.equal(top.command, 'getVisibleChats');
  context.model.loadMore();
  assert.deepEqual(context.timers.delays(), [2000], 'a whole list needs no more pages');
});

test('pages follow each other quickly, the top is read once at the end, then live reads return to the normal interval', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, names('가', 16), { rowCount: 20, nextRow: 16 }));
  assert.ok(context.timers.delays()[0] < 200);
  await step(context, id => rows(id, names('나', 4), { firstRow: 16, rowCount: 20, nextRow: 20 }));
  assert.deepEqual(context.timers.delays(), [0]);
  await step(context, id => rows(id, names('가', 16), { rowCount: 20 }));
  assert.deepEqual(context.timers.delays(), [2000]);
});

test('after the sync a live read moves changed rooms up and keeps every other room', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나', '다'], { rowCount: 3, nextRow: 3 }));
  const live = await step(context, id => rows(id, ['다', '가'], { rowCount: 3 }));
  assert.equal(live.command, 'getVisibleChats');
  assert.deepEqual(context.model.state.chats.map(chat => chat.title), ['다', '가', '나']);
  assert.deepEqual(context.model.state.chats.map(chat => chat.id), ['visible-s-0', 'visible-s-1', 'visible-s-2']);
});

test('rows read while KakaoTalk is scrolled elsewhere do not reorder the list', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나', '다'], { rowCount: 3, nextRow: 3 }));
  await step(context, id => rows(id, ['다'], { firstRow: 2, rowCount: 3 }));
  assert.deepEqual(context.model.state.chats.map(chat => chat.title), ['가', '나', '다']);
});

test('a page that could not scroll shows the rows on screen and tries again at the live interval', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나'], { rowCount: 40, nextRow: 0 }));
  assert.deepEqual(context.model.state.chats.map(chat => chat.title), ['가', '나']);
  assert.deepEqual(context.timers.delays(), [2000]);
  const retry = await step(context, id => rows(id, ['가', '나', '다'], { rowCount: 40, nextRow: 3 }));
  assert.deepEqual(retry.params, { offset: 0, limit: 20 });
  assert.deepEqual(context.model.state.chats.map(chat => chat.title), ['가', '나', '다']);
});

test('a list that shrank below the sync position ends the sync', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나', '다'], { rowCount: 10, nextRow: 3 }));
  await step(context, id => rows(id, [], { firstRow: 3, rowCount: 3, nextRow: 3 }));
  assert.equal(context.model.state.synced, true);
  assert.equal(context.model.state.chats.length, 3);
  assert.deepEqual(context.timers.delays(), [2000]);
});

test('a page that could not scroll mid-sync keeps the rooms found so far', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나', '다'], { rowCount: 40, nextRow: 3 }));
  await step(context, id => rows(id, ['가', '나'], { rowCount: 40, nextRow: 3 }));
  assert.deepEqual(context.model.state.chats.map(chat => chat.title), ['가', '나', '다']);
  const next = await step(context, id => rows(id, ['라'], { firstRow: 3, rowCount: 40, nextRow: 4 }));
  assert.deepEqual(next.params, { offset: 3, limit: 20 });
});

test('a room arriving from below mid-sync moves the sync position down with it', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나'], { rowCount: 40, nextRow: 2 }));
  context.model.holdSync(true);
  await step(context, id => rows(id, ['새 방', '가'], { rowCount: 40 }));
  context.model.holdSync(false);
  const next = await step(context, id => rows(id, ['다'], { firstRow: 3, rowCount: 40, nextRow: 4 }));
  assert.deepEqual(next.params, { offset: 3, limit: 20 });
});

test('a read error keeps the synced rooms and clears itself on the next good read', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가', '나'], { rowCount: 2, nextRow: 2 }));
  await step(context, id => failure(id, 'WINDOW_UNAVAILABLE'));
  assert.equal(context.model.state.chats.length, 2);
  assert.equal(context.model.state.error, 'WINDOW_UNAVAILABLE');
  await step(context, id => rows(id, ['가'], { rowCount: 2 }));
  assert.equal(context.model.state.chats.length, 2);
  assert.equal(context.model.state.error, null);
});

test('one slow read shows no error and the list arrives with the next read', async () => {
  const context = await connectSync();
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  assert.equal(context.model.state.error, null);
  assert.equal(context.model.state.connection, 'connected');
  assert.deepEqual(context.timers.delays(), [2000]);
  const retry = await step(context, id => rows(id, ['가'], { rowCount: 2, nextRow: 1 }));
  assert.deepEqual(retry.params, { offset: 0, limit: 20 });
  assert.equal(context.model.state.chats.length, 1);
  assert.equal(context.model.state.error, null);
});

test('a second slow read in a row shows the error until a good read clears it', async () => {
  const context = await connectSync();
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  assert.equal(context.model.state.error, 'AX_TIMEOUT');
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  assert.equal(context.model.state.error, 'AX_TIMEOUT');
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  assert.equal(context.model.state.error, 'AX_TIMEOUT');
  await step(context, id => rows(id, ['가'], { rowCount: 2, nextRow: 1 }));
  assert.equal(context.model.state.error, null);
});

test('a good read forgives an earlier slow read', async () => {
  const context = await connectSync();
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  await step(context, id => rows(id, ['가'], { rowCount: 2, nextRow: 1 }));
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  assert.equal(context.model.state.chats.length, 1);
  assert.equal(context.model.state.error, null);
});

test('a refresh stays in its loading state through one slow read', async () => {
  const context = await connectVisible();
  await step(context, id => list(id));
  const refreshing = context.model.refresh();
  context.port.receive(failure(context.port.sent.at(-1).id, 'AX_TIMEOUT'));
  await refreshing;
  assert.equal(context.model.state.loading, true);
  assert.equal(context.model.state.error, null);
  await step(context, id => list(id));
  assert.equal(context.model.state.loading, false);
  assert.equal(context.model.state.chats.length, 1);
});

test('a slow read after disconnecting and reconnecting is forgiven again', async () => {
  const context = await connectVisible();
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  context.model.disconnect();
  const connecting = context.model.connect();
  context.port.receive(hello(context.port.sent.at(-1).id));
  await connecting;
  await step(context, id => failure(id, 'AX_TIMEOUT'));
  assert.equal(context.model.state.error, null);
});

test('any other read error still shows at once', async () => {
  const context = await connectSync();
  await step(context, id => failure(id, 'WINDOW_UNAVAILABLE'));
  assert.equal(context.model.state.error, 'WINDOW_UNAVAILABLE');
});

test('a failed page is tried again from the same row', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가'], { rowCount: 2, nextRow: 1 }));
  await step(context, id => failure(id, 'KAKAO_FULL_SCREEN'));
  assert.deepEqual(context.timers.delays(), [2000]);
  const retry = await step(context, id => rows(id, ['나'], { firstRow: 1, rowCount: 2, nextRow: 2 }));
  assert.deepEqual(retry.params, { offset: 1, limit: 20 });
});

test('an open room holds the sync and leaving it continues from the same row', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가'], { rowCount: 3, nextRow: 1 }));
  context.model.holdSync(true);
  const held = await step(context, id => rows(id, ['가'], { rowCount: 3 }));
  assert.equal(held.command, 'getVisibleChats');
  context.model.holdSync(false);
  assert.deepEqual(context.timers.delays(), [0]);
  const resumed = await step(context, id => rows(id, ['나', '다'], { firstRow: 1, rowCount: 3, nextRow: 3 }));
  assert.deepEqual(resumed.params, { offset: 1, limit: 20 });
});

test('hiding the panel mid-sync reads the top once so the host puts KakaoTalk\'s list back', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가'], { rowCount: 3, nextRow: 1 }));
  context.model.setActive(false);
  assert.equal(commands(context.port).at(-1), 'getVisibleChats');
  assert.deepEqual(context.timers.delays(), []);
  context.port.receive(rows(context.port.sent.at(-1).id, ['가'], { rowCount: 3 }));
  await settle();
  assert.deepEqual(context.timers.delays(), []);
});

test('refresh starts the sync again from the top', async () => {
  const context = await connectSync();
  await step(context, id => rows(id, ['가'], { rowCount: 1, nextRow: 1 }));
  const refreshing = context.model.refresh();
  await settle();
  const request = context.port.sent.at(-1);
  assert.deepEqual(request.params, { offset: 0, limit: 20 });
  context.port.receive(rows(request.id, ['나'], { rowCount: 1, nextRow: 1 }));
  await refreshing;
  assert.deepEqual(context.model.state.chats.map(chat => chat.title), ['나']);
  assert.equal(context.model.state.synced, true);
});

test('an old host that names no version is told to update and the connection ends', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive({ version: 1, id: port.sent.at(-1).id, ok: true, data: { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] } });
  await connecting;
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'HOST_UPDATE_NEEDED');
  assert.equal(port.sent.length, 1);
});

test('an extension below the host\'s minimum is told so and the connection ends', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  const answer = hello(port.sent.at(-1).id);
  answer.data.minExtensionVersion = '9.0.0';
  port.receive(answer);
  await connecting;
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'EXTENSION_UPDATE_NEEDED');
});

const claimHello = id => { const answer = syncHello(id); answer.data.capabilities = [...answer.data.capabilities, 'claimHost']; return answer; };
const busy = id => ({ version: 1, id, ok: false, error: { code: 'HOST_BUSY', message: '' } });

test('a host still closing is waited for, one second at a time, with nothing to see', async () => {
  const { model, port, timers } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(claimHello(port.sent.at(-1).id));
  await settle();
  for (let tries = 0; tries < 3; tries++) {
    assert.equal(port.sent.at(-1).command, 'claimHost');
    assert.equal(model.state.connection, 'connecting');
    port.receive(busy(port.sent.at(-1).id));
    await settle();
    assert.deepEqual(timers.delays(), [1000]);
    assert.equal(model.state.error, null);
    timers.fire();
    await settle();
  }
  port.receive({ version: 1, id: port.sent.at(-1).id, ok: true, data: { claimed: true } });
  await connecting;
  assert.equal(model.state.connection, 'connected');
  assert.equal(model.state.error, null);
});

test('after eight tries the panel stops waiting and says another window has it', async () => {
  const { model, port, timers } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(claimHello(port.sent.at(-1).id));
  await settle();
  for (let tries = 0; tries < 8; tries++) {
    port.receive(busy(port.sent.at(-1).id));
    await settle();
    if (tries < 7) { timers.fire(); await settle(); }
  }
  await connecting;
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'HOST_BUSY');
  assert.equal(port.sent.filter(request => request.command === 'claimHost').length, 8);
});

test('a host with no lock to claim connects as before', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(syncHello(port.sent.at(-1).id));
  await connecting;
  assert.equal(model.state.connection, 'connected');
  assert.equal(port.sent.filter(request => request.command === 'claimHost').length, 0);
});

test('closing the panel while waiting ends the wait', async () => {
  const { model, port, timers } = setup();
  model.setSource('kakao-visible');
  void model.connect();
  port.receive(claimHello(port.sent.at(-1).id));
  await settle();
  port.receive(busy(port.sent.at(-1).id));
  await settle();
  model.disconnect();
  const sent = port.sent.length;
  timers.fire();
  await settle();
  assert.equal(port.sent.length, sent);
  assert.equal(model.state.connection, 'offline');
});

test('without samples the panel starts on KakaoTalk with an empty list and cannot go to samples', () => {
  const model = new SidechatModel({ bridge: new NativeBridge({ connectNative: () => portFixture() }) });
  assert.equal(model.state.source, 'kakao-visible');
  assert.deepEqual(model.state.chats, []);
  assert.equal(model.state.selectedId, null);
  model.setSource('mock');
  assert.equal(model.state.source, 'kakao-visible');
  model.dispose();
});

const tabHello = id => ({ version: 1, id, ok: true, data: { readOnly: false, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'openRoom', 'getChatPage', 'setChatTab'], hostVersion: '0.1.4', minExtensionVersion: '0.0.0' } });
const tabReply = (id, tab) => ({ version: 1, id, ok: true, data: { tab } });
const tabbed = (id, titles, tab, extra) => { const reply = rows(id, titles, extra); reply.data.tab = tab; return reply; };
const lastSent = port => port.sent.at(-1);

async function connectTabs(tab = 'chats') {
  const port = portFixture();
  const timers = fakeTimers();
  const bridge = new NativeBridge({ connectNative: () => port });
  const model = new SidechatModel({ bridge, setTimer: timers.setTimer, clearTimer: timers.clearTimer, liveIntervalMs: 2000, tab });
  const connecting = model.connect();
  port.receive(tabHello('sidechat-1'));
  await settle();
  return { model, port, timers, connecting };
}

test('a host that can switch lists is told the panel\'s tab before the first read', async () => {
  const { model, port, timers, connecting } = await connectTabs('openChats');
  assert.deepEqual(lastSent(port), { version: 1, id: 'sidechat-2', command: 'setChatTab', params: { tab: 'openChats' } });
  assert.deepEqual(timers.delays(), [], 'nothing is read before the host has switched');
  port.receive(tabReply('sidechat-2', 'openChats'));
  await connecting;
  assert.equal(model.state.connection, 'connected');
  assert.equal(model.state.tab, 'openChats');
  assert.deepEqual(timers.delays(), [0]);
  model.dispose();
});

test('switching tabs asks the host to switch and keeps each tab\'s list for coming back', async () => {
  const { model, port, timers, connecting } = await connectTabs();
  port.receive(tabReply('sidechat-2', 'chats'));
  await connecting;
  timers.fire();
  port.receive(tabbed('sidechat-3', ['가', '나'], 'chats', { rowCount: 2, nextRow: 2 }));
  await settle();
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['가', '나']);
  const switching = model.setTab('openChats');
  assert.equal(model.state.tab, 'openChats');
  assert.deepEqual(model.state.chats, []);
  assert.deepEqual(lastSent(port).params, { tab: 'openChats' });
  port.receive(tabReply(lastSent(port).id, 'openChats'));
  await switching;
  assert.deepEqual(timers.delays(), [0]);
  timers.fire();
  assert.deepEqual(lastSent(port).params, { offset: 0, limit: 20 }, 'the other tab is read from its start');
  port.receive(tabbed(lastSent(port).id, ['오픈'], 'openChats', { rowCount: 1, nextRow: 1 }));
  await settle();
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['오픈']);
  void model.setTab('chats');
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['가', '나'], 'the first list comes back at once');
  assert.equal(model.state.synced, true);
  model.dispose();
});

test('a read that shows the other list is left out', async () => {
  const { model, port, timers, connecting } = await connectTabs();
  port.receive(tabReply('sidechat-2', 'chats'));
  await connecting;
  timers.fire();
  port.receive(tabbed('sidechat-3', ['오픈'], 'openChats', { rowCount: 1, nextRow: 1 }));
  await settle();
  assert.deepEqual(model.state.chats, []);
  assert.equal(model.state.synced, false);
  assert.deepEqual(timers.delays(), [2000], 'the list tries again later');
  model.dispose();
});

test('out of sight the panel gives KakaoTalk its own list back, and takes its tab again on return', async () => {
  const { model, port, timers, connecting } = await connectTabs('openChats');
  port.receive(tabReply('sidechat-2', 'openChats'));
  await connecting;
  model.setActive(false);
  assert.deepEqual(lastSent(port).params, { tab: null });
  assert.deepEqual(timers.delays(), []);
  model.setActive(true);
  assert.deepEqual(lastSent(port).params, { tab: 'openChats' });
  assert.deepEqual(timers.delays(), [0]);
  model.dispose();
});

const listsHello = id => ({ version: 1, id, ok: true, data: { readOnly: false, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'openRoom', 'getChatPage', 'setChatTab', 'getChatLists'], hostVersion: '0.1.6', minExtensionVersion: '0.0.0' } });
const listsReply = (id, lists) => ({ version: 1, id, ok: true, data: { lists } });

async function connectLists(tab = 'chats') {
  const port = portFixture();
  const timers = fakeTimers();
  const bridge = new NativeBridge({ connectNative: () => port });
  const model = new SidechatModel({ bridge, setTimer: timers.setTimer, clearTimer: timers.clearTimer, liveIntervalMs: 2000, tab });
  const connecting = model.connect();
  port.receive(listsHello('sidechat-1'));
  await settle();
  return { model, port, timers, connecting };
}

test('KakaoTalk with one chat list hides the toggle and never picks a list', async () => {
  const { model, port, timers, connecting } = await connectLists('openChats');
  assert.deepEqual(lastSent(port), { version: 1, id: 'sidechat-2', command: 'getChatLists' }, 'the shape is asked before anything else');
  port.receive(listsReply('sidechat-2', 'single'));
  await connecting;
  assert.equal(model.state.connection, 'connected');
  assert.equal(model.state.lists, 'single');
  assert.equal(model.state.tab, 'chats', 'the one list shows as 채팅');
  assert.equal(model.canSwitchTabs, false);
  assert.equal(port.sent.filter(m => m.command === 'setChatTab').length, 0);
  assert.deepEqual(timers.delays(), [0]);
  const sent = port.sent.length;
  await model.setTab('openChats');
  assert.equal(port.sent.length, sent, 'the hidden toggle does nothing');
  model.setActive(false);
  assert.deepEqual(lastSent(port).params, { tab: null }, 'out of sight KakaoTalk still gets its pane back');
  model.setActive(true);
  assert.equal(lastSent(port).command, 'getChatLists', 'back in sight the shape is asked again');
  model.dispose();
});

test('KakaoTalk with two lists keeps the toggle and the panel\'s pick', async () => {
  const { model, port, connecting } = await connectLists('openChats');
  port.receive(listsReply('sidechat-2', 'split'));
  await settle();
  assert.deepEqual(lastSent(port), { version: 1, id: 'sidechat-3', command: 'setChatTab', params: { tab: 'openChats' } });
  port.receive(tabReply('sidechat-3', 'openChats'));
  await connecting;
  assert.equal(model.state.lists, 'split');
  assert.equal(model.state.tab, 'openChats');
  assert.equal(model.canSwitchTabs, true);
  model.dispose();
});

test('a shape not known yet is asked again after a read, and the pick comes back when lists split again', async () => {
  const { model, port, timers, connecting } = await connectLists('openChats');
  port.receive(listsReply('sidechat-2', null));
  await settle();
  assert.deepEqual(lastSent(port).params, { tab: 'openChats' }, 'until the shape is known the panel acts as before');
  port.receive(tabReply('sidechat-3', null));
  await connecting;
  assert.equal(model.state.lists, null);
  timers.fire();
  port.receive(tabbed(lastSent(port).id, ['가'], null, { rowCount: 1, nextRow: 1 }));
  await settle();
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['가']);
  assert.equal(lastSent(port).command, 'getChatLists');
  port.receive(listsReply(lastSent(port).id, 'single'));
  await settle();
  assert.equal(model.state.lists, 'single');
  assert.equal(model.state.tab, 'chats');
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['가'], 'the list read is kept');
  model.setActive(false);
  model.setActive(true);
  port.receive(listsReply(lastSent(port).id, 'split'));
  await settle();
  assert.equal(model.state.tab, 'openChats', 'the earlier pick comes back');
  assert.deepEqual(lastSent(port).params, { tab: 'openChats' });
  model.dispose();
});

test('with an older host the tab cannot change and nothing is sent about it', async () => {
  const { model, port, timers } = await connectVisible();
  timers.fire();
  const sent = port.sent.length;
  await model.setTab('openChats');
  assert.equal(model.state.tab, 'chats');
  assert.equal(model.canSwitchTabs, false);
  assert.equal(port.sent.length, sent);
  model.dispose();
});

test('the last list shows at once when the panel opens again, and the first read replaces it quietly', async () => {
  const { model, port, timers } = setup();
  model.setSource('kakao-visible');
  const kept = [{ id: 'visible-old-0', title: '지난 목록', preview: '지난 미리보기', time: null, unreadCount: 0, isSelf: false }];
  model.showCached({ tab: 'chats', chats: kept, rowCount: 40 });
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['지난 목록']);
  assert.equal(model.state.listOrigin, 'cache');
  assert.equal(model.state.rowCount, 40);
  const connecting = model.connect();
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['지난 목록'], 'connecting keeps the last list on screen');
  port.receive(hello('sidechat-1'));
  await connecting;
  timers.fire();
  port.receive(list('sidechat-2'));
  await settle();
  assert.deepEqual(model.state.chats.map(chat => chat.title), ['합성 테스트']);
  assert.equal(model.state.listOrigin, 'host');
  model.dispose();
});

test('a kept list for the other tab, or one kept when a list already shows, is not shown', () => {
  const { model } = setup();
  model.setSource('kakao-visible');
  model.showCached({ tab: 'openChats', chats: [{ id: 'visible-old-0', title: '오픈', preview: '', time: null, unreadCount: 0, isSelf: false }], rowCount: 1 });
  assert.deepEqual(model.state.chats, []);
  model.showCached({ tab: 'chats', chats: 'not a list', rowCount: 1 });
  assert.deepEqual(model.state.chats, []);
  model.dispose();
});
