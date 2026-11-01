import test from 'node:test';
import assert from 'node:assert/strict';
import { NativeBridge } from '../src/bridge.mjs';
import { SidechatModel } from '../src/model.mjs';
import { offlineMockChats } from '../src/mock-data.mjs';
import { portFixture } from './helpers.mjs';

// Every connection, timer and response is synthetic. No native host is opened.
const makeList = id => ({ version: 1, id, ok: true, data: {
  source: 'kakao-visible', observedAt: '2026-10-28T00:00:00Z', partial: true, firstRow: 0, rowCount: 1,
  chats: [1, 2].map(index => ({
    id: `synthetic-${index}`, title: '합성 항목', preview: '합성 미리보기',
    time: null, unreadCount: null, isSelf: false,
  })),
} });

async function populated(t) {
  const port = portFixture();
  const timers = new Map();
  let timerId = 0;
  let connections = 0;
  const bridge = new NativeBridge({
    connectNative: host => { assert.equal(host, 'com.sidechat.host'); connections++; return port; },
    setTimer: callback => { timers.set(++timerId, callback); return timerId; },
    clearTimer: id => timers.delete(id),
  });
  const model = new SidechatModel({ bridge, sampleChats: offlineMockChats });
  t.after(() => model.dispose());
  model.setSource('kakao-visible');
  const connecting = model.connect();
  port.receive({ version: 1, id: port.sent.at(-1).id, ok: true, data: {
    readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'], hostVersion: '0.1.2', minExtensionVersion: '0.0.0',
  } });
  await connecting;
  const reading = model.refresh();
  const readId = port.sent.at(-1).id;
  port.receive(makeList(readId));
  await reading;
  model.select('synthetic-2');
  assert.equal(model.state.chats.length, 2);
  assert.equal(model.state.selectedId, 'synthetic-2');
  assert.notEqual(model.state.chats[1].preview, null);
  assert.notEqual(model.state.observedAt, null);
  assert.equal(model.state.listOrigin, 'host');
  assert.equal(timers.size, 0);
  return { model, port, timers, readId, connections: () => connections };
}

function assertCleared(model) {
  const state = model.state;
  assert.equal(state.chats.length, 0);
  assert.equal(state.selectedId, null);
  assert.equal(state.observedAt, null);
  assert.equal(state.listOrigin, null);
  assert.equal(state.loading, false);
}

test('manual disconnect clears a populated list and cannot read or accept late data', async t => {
  const { model, port, timers, readId } = await populated(t);
  const requests = port.sent.length;
  model.disconnect();
  assertCleared(model);
  port.receive(makeList(readId));
  await model.refresh();
  assertCleared(model);
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'DISCONNECTED');
  assert.equal(port.closed, true);
  assert.equal(port.sent.length, requests);
  assert.equal(timers.size, 0);
});

test('native disconnect clears a populated list and ignores late data', async t => {
  const { model, port, readId } = await populated(t);
  port.terminate();
  port.receive(makeList(readId));
  assertCleared(model);
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'DISCONNECTED');
  assert.equal(port.closed, true);
});

test('panel disposal clears a populated list and prevents further actions', async t => {
  const { model, port, readId } = await populated(t);
  const requests = port.sent.length;
  model.dispose();
  port.receive(makeList(readId));
  model.select('synthetic-2');
  model.setSource('mock');
  await model.connect();
  await model.refresh();
  assertCleared(model);
  assert.equal(model.state.connection, 'offline');
  assert.equal(port.closed, true);
  assert.equal(port.sent.length, requests);
});

test('source change clears a populated list and prior selection without a request', async t => {
  const { model, port } = await populated(t);
  const requests = port.sent.length;
  model.setSource('mock');
  model.select('synthetic-2');
  assertCleared(model);
  assert.equal(model.state.source, 'mock');
  assert.equal(port.sent.length, requests);
});

test('refresh timeout clears previously populated data without an automatic retry', async t => {
  const { model, port, timers, connections } = await populated(t);
  const reading = model.refresh();
  const readId = port.sent.at(-1).id;
  assert.equal(model.state.chats.length, 0);
  assert.equal(timers.size, 1);
  [...timers.values()][0]();
  port.receive(makeList(readId));
  await reading;
  assertCleared(model);
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'TIMEOUT');
  assert.equal(port.closed, true);
  assert.equal(connections(), 1);
  assert.equal(timers.size, 0);
});

test('native read error clears previously populated data and exposes only its code', async t => {
  const { model, port } = await populated(t);
  const reading = model.refresh();
  port.receive({ version: 1, id: port.sent.at(-1).id, ok: false, error: {
    code: 'AX_NOT_TRUSTED', message: 'SYNTHETIC_PRIVATE_DETAIL',
  } });
  await reading;
  assertCleared(model);
  assert.equal(model.state.error, 'AX_NOT_TRUSTED');
  assert.equal(JSON.stringify(model.state).includes('SYNTHETIC_PRIVATE_DETAIL'), false);
});

test('invalid refresh response clears previously populated data and closes the port', async t => {
  const { model, port, timers } = await populated(t);
  const reading = model.refresh();
  const id = port.sent.at(-1).id;
  port.receive({ ...makeList(id), version: 2 });
  port.receive(makeList(id));
  await reading;
  assertCleared(model);
  assert.equal(model.state.connection, 'offline');
  assert.equal(model.state.error, 'INVALID_RESPONSE');
  assert.equal(port.closed, true);
  assert.equal(timers.size, 0);
});
