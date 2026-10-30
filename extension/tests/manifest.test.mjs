import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const manifest = JSON.parse(readFileSync(new URL('../manifest.json', import.meta.url)));
const policy = Object.fromEntries(manifest.content_security_policy.extension_pages.split(';').map(part => part.trim().split(/\s+/)).map(([name, ...values]) => [name, values]));

test('the panel shows images it builds in memory but loads nothing from the network', () => {
  // Photos and link-preview images arrive from the host as data: URLs; the attachment tray previews blob: URLs.
  assert.deepEqual(policy['img-src'].sort(), ["'self'", 'blob:', 'data:']);
  assert.deepEqual(policy['connect-src'], ["'none'"]);
  assert.deepEqual(policy['script-src'], ["'self'"]);
  assert.deepEqual(policy['default-src'], ["'self'"]);
});
