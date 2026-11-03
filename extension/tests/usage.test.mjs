import test from 'node:test';
import assert from 'node:assert/strict';
import { reportUsage, usageLabel, usageTitle } from '../src/usage.mjs';

test('an old host without setUsage is never asked', async () => {
  let asked = 0;
  const bridge = { request: async () => { asked++; return {}; } };
  assert.equal(await reportUsage(bridge, ['hello', 'claimHost'], { theme: 'glass' }), null);
  assert.equal(asked, 0);
});

test('the reply is passed on and a failure only means no answer', async () => {
  const reply = { consent: true, installId: '0f8e2c1a-1b2c-4d3e-8f90-112233445566' };
  const sent = [];
  const bridge = { request: async (command, params) => { sent.push([command, params]); return reply; } };
  assert.deepEqual(await reportUsage(bridge, ['setUsage'], { theme: 'terminal' }), reply);
  assert.deepEqual(sent, [['setUsage', { theme: 'terminal' }]]);
  const failing = { request: async () => { throw new Error('HOST_BUSY'); } };
  assert.equal(await reportUsage(failing, ['setUsage'], {}), null);
});

test('the chip says whether usage is sent and what goes', () => {
  assert.equal(usageLabel(true), '사용량 켬');
  assert.equal(usageLabel(false), '사용량 끔');
  assert.equal(usageLabel(null), '사용량 끔');
  assert.match(usageTitle(true), /대화 내용은 보내지 않아요/);
  assert.match(usageTitle(false), /켜면/);
});
