import test from 'node:test';
import assert from 'node:assert/strict';
import { NativeBridge } from '../src/bridge.mjs';
import { SidechatModel } from '../src/model.mjs';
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
  const model = new SidechatModel({ bridge, setTimer: timers.setTimer, clearTimer: timers.clearTimer, liveIntervalMs: 2000 });
  return { model, port, timers, connections: () => connections };
}

const settle = () => new Promise(resolve => setImmediate(resolve));
const hello = id => ({ version: 1, id, ok: true, data: { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] } });
const list = (id, source = 'kakao-visible') => ({ version: 1, id, ok: true, data: {
  source, observedAt: '2026-10-27T11:00:00Z', partial: true,
  chats: [{ id: source === 'mock' ? 'mock-1' : 'visible-1', title: '합성 테스트', preview: '시험용 미리보기', time: null, unreadCount: null, isSelf: false }],
} });
const visible = (id, rooms) => ({ version: 1, id, ok: true, data: {
  source: 'kakao-visible', observedAt: '2026-10-29T11:00:00Z', partial: true,
  chats: rooms.map(([title, preview], index) => ({ id: `visible-s-${index}`, title, preview, time: null, unreadCount: 0, isSelf: false })),
} });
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
  const model = new SidechatModel({ bridge });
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
