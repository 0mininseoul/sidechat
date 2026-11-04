import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { errorHelp } from '../src/errors.mjs';
import { disconnectCode } from '../src/protocol.mjs';
import { photoErrorText } from '../src/view-room.mjs';

const swift = readFileSync(new URL('../../host/Sources/Protocol.swift', import.meta.url), 'utf8');
const hostCodes = [...swift.matchAll(/code: "([A-Z_]+)"/g)].map(match => match[1]);
// These mean a bug or are handled before they reach a banner: a person can do nothing with them. Capture failures are
// shown in the photo itself.
const captureCodes = hostCodes.filter(code => code.startsWith('CAPTURE_') && code !== 'CAPTURE_DENIED');
const unseen = new Set(['FRAME_INVALID', 'FRAME_TOO_LARGE', 'FRAME_TIMEOUT', 'JSON_INVALID', 'REQUEST_INVALID', 'VERSION_UNSUPPORTED', 'COMMAND_UNSUPPORTED',
  ...captureCodes, 'IMAGE_UNAVAILABLE', 'LINK_BLOCKED', 'LINK_SKIPPED', 'LINK_FAILED', 'WALLPAPER_UNAVAILABLE', 'KAKAO_IN_USE']);

test('Chrome\'s reasons for losing the host become static codes', () => {
  assert.equal(disconnectCode('Specified native messaging host not found.'), 'HOST_MISSING');
  assert.equal(disconnectCode('Access to the specified native messaging host is forbidden.'), 'HOST_FORBIDDEN');
  assert.equal(disconnectCode('Native host has exited.'), 'DISCONNECTED');
  assert.equal(disconnectCode(undefined), 'DISCONNECTED');
});

test('everything a person can meet says what happened in a sentence of its own', () => {
  const fallback = errorHelp('NOT_A_CODE').text;
  assert.ok(hostCodes.length > 30);
  for (const code of hostCodes.filter(code => !unseen.has(code))) assert.notEqual(errorHelp(code).text, fallback, code);
  for (const code of ['CONNECT_FAILED', 'DISCONNECTED', 'TIMEOUT', 'INVALID_RESPONSE', 'HOST_MISSING', 'HOST_FORBIDDEN', 'HOST_UPDATE_NEEDED', 'EXTENSION_UPDATE_NEEDED', 'TIME_FORMAT_UNSUPPORTED']) {
    assert.notEqual(errorHelp(code).text, fallback, code);
  }
});

test('a missing permission leads to its setting, and a lost connection to connecting again', () => {
  assert.equal(errorHelp('AX_NOT_TRUSTED').action, 'accessibility');
  for (const code of ['HOST_MISSING', 'DISCONNECTED', 'CONNECT_FAILED', 'TIMEOUT', 'HOST_BUSY']) assert.equal(errorHelp(code).action, 'reconnect', code);
  assert.equal(errorHelp('KAKAO_NOT_RUNNING').action, null);
  assert.equal(errorHelp('ROOM_CHANGED').action, null);
});

test('an old extension is told what fits how it was installed', () => {
  assert.match(errorHelp('EXTENSION_UPDATE_NEEDED', { store: true }).text, /기다려/);
  assert.match(errorHelp('EXTENSION_UPDATE_NEEDED', { store: false }).text, /다시 불러와/);
});

test('a hidden chat list names both ways out, and full screen does not offer them', () => {
  assert.match(errorHelp('WINDOW_UNAVAILABLE').text, /모든 데스크탑/);
  assert.match(errorHelp('WINDOW_UNAVAILABLE').text, /같은 데스크탑/);
  assert.doesNotMatch(errorHelp('KAKAO_FULL_SCREEN').text, /데스크탑/);
});

test('KakaoTalk on another pane says Sidechat switches once the user leaves KakaoTalk', () => {
  assert.match(errorHelp('KAKAO_OTHER_PANE').text, /채팅 탭/);
  assert.equal(errorHelp('KAKAO_OTHER_PANE').action, null);
});

test('a photo that failed says why in a sentence of its own', () => {
  const plain = photoErrorText('NOT_A_CODE');
  assert.ok(captureCodes.length >= 5);
  for (const code of [...captureCodes.filter(code => code !== 'CAPTURE_FAILED'), 'IMAGE_UNAVAILABLE', 'ROOM_UNAVAILABLE', 'AX_TIMEOUT']) assert.notEqual(photoErrorText(code), plain, code);
});
