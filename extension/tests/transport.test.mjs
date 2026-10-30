import test from 'node:test';
import assert from 'node:assert/strict';
import { NativeBridge } from '../src/bridge.mjs';
import { portFixture } from './helpers.mjs';

const hello = id => ({ version: 1, id, ok: true, data: { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] } });

test('unknown commands are rejected before they reach the native port', async () => {
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  bridge.connect();
  await assert.rejects(bridge.request('deleteMessage'), { code: 'UNSUPPORTED_COMMAND' });
  await assert.rejects(bridge.request('sendMessage'), { code: 'INVALID_REQUEST' });
  assert.deepEqual(port.sent, []);
  bridge.disconnect();
});

test('room commands send their params in the versioned envelope', async () => {
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  bridge.connect();
  const pending = bridge.request('openRoom', { chatId: 'visible-s-0', title: '합성' });
  assert.deepEqual(port.sent, [{ version: 1, id: 'sidechat-1', command: 'openRoom', params: { chatId: 'visible-s-0', title: '합성' } }]);
  bridge.disconnect();
  await assert.rejects(pending, { code: 'DISCONNECTED' });
});

test('connect uses the fixed host and sends only the versioned allowed envelope', async () => {
  const port = portFixture();
  let host;
  const bridge = new NativeBridge({ connectNative: value => { host = value; return port; } });
  bridge.connect();
  assert.equal(host, 'com.sidechat.host');
  const result = bridge.request('hello');
  assert.deepEqual(port.sent, [{ version: 1, id: 'sidechat-1', command: 'hello' }]);
  port.receive(hello('sidechat-1'));
  assert.deepEqual(await result, { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] });
  bridge.disconnect();
});

test('a disconnected bridge rejects a request without opening a connection', async () => {
  let calls = 0;
  const bridge = new NativeBridge({ connectNative: () => { calls++; return portFixture(); } });
  await assert.rejects(bridge.request('getVisibleChats'), { code: 'DISCONNECTED' });
  assert.equal(calls, 0);
});

test('native disconnect rejects pending data and ignores a late reply', async () => {
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  const reasons = [];
  bridge.onDisconnect(code => reasons.push(code));
  bridge.connect();
  const pending = bridge.request('hello');
  const rejected = assert.rejects(pending, { code: 'DISCONNECTED' });
  port.terminate();
  port.receive(hello('sidechat-1'));
  await rejected;
  assert.deepEqual(reasons, ['DISCONNECTED']);
});

test('a mismatched response ID closes the bridge and rejects current data', async () => {
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  bridge.connect();
  const rejected = assert.rejects(bridge.request('hello'), { code: 'INVALID_RESPONSE' });
  port.receive(hello('unrelated-id'));
  await rejected;
  assert.equal(port.closed, true);
});

test('request timeout clears the connection without an automatic retry', async () => {
  const port = portFixture();
  let calls = 0;
  let expire;
  const bridge = new NativeBridge({
    connectNative: () => { calls++; return port; },
    setTimer: callback => { expire = callback; return 1; }, clearTimer: () => {}, requestTimeoutMs: 20,
  });
  bridge.connect();
  const rejected = assert.rejects(bridge.request('hello'), { code: 'TIMEOUT' });
  expire();
  await rejected;
  assert.equal(port.closed, true);
  assert.equal(calls, 1);
});

test('cancelled source requests cannot interfere with a new request on the same port', async () => {
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  bridge.connect();
  const rejected = assert.rejects(bridge.request('hello'), { code: 'CANCELLED' });
  bridge.cancelPending();
  await rejected;
  const current = bridge.request('hello');
  port.receive(hello('sidechat-1'));
  port.receive(hello('sidechat-2'));
  assert.equal((await current).readOnly, true);
  assert.equal(port.closed, false);
  bridge.disconnect();
});

test('manual reconnect accepts a new response while rejecting the old pending one', async () => {
  const first = portFixture();
  const second = portFixture();
  let connects = 0;
  const bridge = new NativeBridge({ connectNative: () => ++connects === 1 ? first : second });
  bridge.connect();
  const rejected = assert.rejects(bridge.request('hello'), { code: 'DISCONNECTED' });
  bridge.disconnect();
  await rejected;
  bridge.connect();
  const current = bridge.request('hello');
  first.receive(hello('sidechat-1'));
  second.receive(hello('sidechat-2'));
  assert.equal((await current).readOnly, true);
  assert.equal(connects, 2);
  bridge.disconnect();
});

test('native errors expose only a code, with no native message or payload', async () => {
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  bridge.connect();
  const rejected = assert.rejects(bridge.request('hello'), error => {
    assert.equal(error.code, 'AX_NOT_TRUSTED');
    assert.equal(error.message, 'AX_NOT_TRUSTED');
    assert.equal(error.message.includes('Private'), false);
    return true;
  });
  port.receive({ version: 1, id: 'sidechat-1', ok: false, error: { code: 'AX_NOT_TRUSTED', message: 'Private native information' } });
  await rejected;
  bridge.disconnect();
});

test('default timers preserve the browser global receiver through a native roundtrip', async t => {
  // Browser timer APIs reject a NativeBridge receiver with Illegal invocation.
  t.mock.method(globalThis, 'setTimeout', function () {
    if (this !== globalThis) throw new TypeError('Illegal invocation');
    return 1;
  });
  t.mock.method(globalThis, 'clearTimeout', function () {
    if (this !== globalThis) throw new TypeError('Illegal invocation');
  });
  const port = portFixture();
  const bridge = new NativeBridge({ connectNative: () => port });
  bridge.connect();
  const result = bridge.request('hello').then(data => ({ data }), error => ({ error }));
  assert.doesNotThrow(() => port.receive(hello('sidechat-1')));
  const outcome = await result;
  assert.equal(outcome.error, undefined);
  assert.equal(outcome.data.readOnly, true);
  bridge.disconnect();
});

test('injected timers are called without receiving the bridge as this', async () => {
  let scheduleReceiver;
  let cancelReceiver;
  const port = portFixture();
  const bridge = new NativeBridge({
    connectNative: () => port,
    setTimer: function () { scheduleReceiver = this; return 1; },
    clearTimer: function () { cancelReceiver = this; },
  });
  bridge.connect();
  const result = bridge.request('hello');
  port.receive(hello('sidechat-1'));
  assert.equal((await result).readOnly, true);
  assert.equal(scheduleReceiver, undefined);
  assert.equal(cancelReceiver, undefined);
  bridge.disconnect();
});

test('slow commands get a longer reply window than the port default', () => {
  const port = portFixture();
  const delays = [];
  const bridge = new NativeBridge({ connectNative: () => port, setTimer: (callback, ms) => { delays.push(ms); return delays.length; }, clearTimer: () => {} });
  bridge.connect();
  bridge.request('hello').catch(() => {});
  bridge.request('getLinkPreview', { url: 'https://a.example/' }).catch(() => {});
  bridge.request('sendMessage', { roomToken: 'abcDEF0123456789', text: '안녕', draftAtOpen: '', requestId: 'send-1' }).catch(() => {});
  bridge.request('getVisibleChats').catch(() => {});
  // The host answers one request at a time, so a list read queued behind a send must not time out the port.
  assert.deepEqual(delays, [5000, 8000, 15000, 15000]);
  bridge.disconnect();
});
