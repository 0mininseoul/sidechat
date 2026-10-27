import test from 'node:test';
import assert from 'node:assert/strict';
import { NativeBridge } from '../src/bridge.mjs';
import { RoomsideModel } from '../src/model.mjs';
import { portFixture } from './helpers.mjs';

function setup() {
  const port = portFixture();
  let connections = 0;
  const bridge = new NativeBridge({ connectNative: () => { connections++; return port; } });
  const model = new RoomsideModel({ bridge });
  return { model, port, connections: () => connections };
}

const settle = () => new Promise(resolve => setImmediate(resolve));
const hello = id => ({ version: 1, id, ok: true, data: { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] } });
const list = (id, source = 'kakao-visible') => ({ version: 1, id, ok: true, data: {
  source, observedAt: '2026-10-27T11:00:00Z', partial: true,
  chats: [{ id: source === 'mock' ? 'mock-1' : 'visible-1', title: '합성 테스트', preview: '시험용 미리보기', time: null, unreadCount: null, isSelf: false }],
} });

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

test('connecting in visible mode sends hello but waits for an explicit read', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(hello('roomside-1'));
  await connecting;
  assert.deepEqual(port.sent.map(message => message.command), ['hello']);
  assert.equal(model.state.connection, 'connected');
  const reading = model.refresh();
  assert.deepEqual(port.sent.map(message => message.command), ['hello', 'getVisibleChats']);
  port.receive(list('roomside-2'));
  await reading;
  assert.equal(model.state.chats[0].preview, '시험용 미리보기');
  model.dispose();
});

test('an explicit sample connection fetches only hello and mock data', async () => {
  const { model, port } = setup();
  const connecting = model.connect();
  port.receive(hello('roomside-1'));
  await settle();
  assert.deepEqual(port.sent.map(message => message.command), ['hello', 'getMockChats']);
  port.receive(list('roomside-2', 'mock'));
  await connecting;
  assert.equal(model.state.listOrigin, 'host');
  assert.equal(model.state.source, 'mock');
  model.dispose();
});

test('selecting a visible row stays local and never requests a conversation body', async () => {
  const { model, port } = setup();
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive(hello('roomside-1'));
  await connecting;
  const reading = model.refresh();
  port.receive(list('roomside-2'));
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
  port.receive(hello('roomside-1'));
  await connecting;
  const reading = model.refresh();
  model.setSource('mock');
  port.receive(list('roomside-2'));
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
  port.receive(hello('roomside-1'));
  await connecting;
  const reading = model.refresh();
  port.terminate();
  port.receive(list('roomside-2'));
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
  port.receive(hello('roomside-1'));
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
  const model = new RoomsideModel({ bridge });
  model.setSource('kakao-visible');
  const failed = model.connect();
  first.receive({ version: 1, id: 'roomside-1', ok: false, error: { code: 'ORIGIN_DENIED', message: 'Origin denied.' } });
  await failed;
  assert.equal(first.closed, true);
  assert.equal(model.state.connection, 'offline');
  const reconnecting = model.connect();
  second.receive(hello('roomside-2'));
  await reconnecting;
  assert.equal(model.state.connection, 'connected');
  assert.equal(model.state.error, null);
  model.dispose();
});

test('changing modes during a handshake cancels it and leaves no pending connection', async () => {
  const { model, port } = setup();
  const connecting = model.connect();
  model.setSource('kakao-visible');
  port.receive(hello('roomside-1'));
  await connecting;
  assert.equal(port.closed, true);
  assert.equal(model.state.connection, 'offline');
  assert.deepEqual(model.state.chats, []);
  assert.deepEqual(port.sent.map(message => message.command), ['hello']);
  model.dispose();
});
