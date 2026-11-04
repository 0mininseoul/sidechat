import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// The committed host/GeneratedOrigin.swift must match what the build writes from the version and identity files, so a
// version bump that skips the build is caught before a DMG ships a host that reports an old version.
const read = path => readFileSync(new URL(`../../${path}`, import.meta.url), 'utf8');
const source = read('host/GeneratedOrigin.swift');
const value = name => JSON.parse(source.match(new RegExp(`^let ${name} = (.+)$`, 'm'))[1]);

test('the generated host version matches package.json and the manifest', () => {
  const version = JSON.parse(read('package.json')).version;
  assert.equal(value('hostVersion'), version);
  assert.equal(JSON.parse(read('extension/manifest.json')).version, version);
});

test('the generated origins include the fixed extension', () => {
  assert.ok(value('allowedExtensionOrigins').includes(JSON.parse(read('build/identity.json')).origin));
});
