import test from 'node:test';
import assert from 'node:assert/strict';
import { prepareSidePanelOpener } from '../src/panel-opener.mjs';

test('keeps the sidebar button unavailable outside a supported extension', async () => {
  assert.equal(await prepareSidePanelOpener(undefined), null);
  assert.equal(await prepareSidePanelOpener({ sidePanel: {} }), null);
});

test('prepares a window ID once and opens only synchronously from the later action', async () => {
  const calls = [];
  const api = {
    windows: { getCurrent() { calls.push('window'); return Promise.resolve({ id: 7 }); } },
    sidePanel: { open(options) { calls.push({ open: options }); return Promise.resolve(); } },
  };
  const open = await prepareSidePanelOpener(api);
  assert.equal(typeof open, 'function');
  assert.deepEqual(calls, ['window']);
  const result = open();
  // The public open API must run before leaving the click's user gesture.
  assert.deepEqual(calls, ['window', { open: { windowId: 7 } }]);
  assert.equal(await result, true);
});

test('hides the action if the current window cannot be identified', async () => {
  const api = { windows: { getCurrent: () => Promise.resolve({ id: -1 }) }, sidePanel: { open: () => assert.fail('must not open') } };
  assert.equal(await prepareSidePanelOpener(api), null);
});

test('turns public API errors into a safe boolean without propagating details', async () => {
  for (const open of [() => { throw new Error('Private browser detail'); }, () => Promise.reject(new Error('Private browser detail'))]) {
    const opener = await prepareSidePanelOpener({ windows: { getCurrent: () => Promise.resolve({ id: 9 }) }, sidePanel: { open } });
    assert.equal(await opener(), false);
  }
});

test('keeps the action hidden if reading window metadata fails', async () => {
  assert.equal(await prepareSidePanelOpener({ windows: { getCurrent: () => Promise.reject(new Error('Private browser detail')) }, sidePanel: { open() {} } }), null);
});
