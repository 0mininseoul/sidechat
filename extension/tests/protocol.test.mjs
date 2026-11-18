import test from 'node:test';
import assert from 'node:assert/strict';
import { validateParams, validateResponse, responseLimit, COMMANDS, MIN_HOST_VERSION, compareVersions, versionProblem } from '../src/protocol.mjs';

const ok = (command, data) => validateResponse({ version: 1, id: 'r-1', ok: true, data }, { id: 'r-1', command });
const bad = (command, data) => assert.throws(() => ok(command, data), { code: 'INVALID_RESPONSE' }, command);
const token = 'abcDEF0123456789';
const image = { mime: 'image/jpeg', base64: '/9j/4AAQ', width: 2, height: 3 };
const message = { kind: 'text', mine: false, sender: '합성', time: '오후 3:12', text: '합성 본문', unreadCount: 1,
  imageId: null, itemId: null, width: null, height: null, urls: [], images: [] };

const cases = {
  openRoom: [{ roomToken: token, title: '합성 방', members: 3, draft: '' }, { roomToken: 'bad token!', title: '합성', members: 3, draft: '' }],
  getRoomMessages: [{ messages: [message], atStart: false, observedAt: '2026-10-30T01:00:00Z' }, { messages: [{ ...message, kind: 'html' }], atStart: false, observedAt: '2026-10-30T01:00:00Z' }],
  getRoomImage: [image, { ...image, mime: 'image/png' }],
  showInKakao: [{ shown: true }, { shown: 'yes' }],
  getRoomDate: [{ text: '2026년 10월 30일 목요일' }, { text: '' }],
  getRoomReply: [{ to: '합성', quote: '인용한 글' }, { to: null, quote: null }],
  getLinkPreview: [{ url: 'https://a.example/x', title: '제목', description: null, siteName: null, image }, { url: 'https://a.example/x', title: 7, description: null, siteName: null, image: null }],
  sendMessage: [{ status: 'draftChanged', draft: '바뀐 글' }, { status: 'sent', draft: '남은 글' }],
  stagePhoto: [{ stageId: 'stage-1' }, { stageId: '' }],
  sendPhotos: [{ status: 'unconfirmed' }, { status: 'draftChanged' }],
  closeRoom: [{ closed: true }, { closed: true, extra: 1 }],
  openCaptureSettings: [{ opened: true }, { opened: false }],
  getWallpaper: [image, { ...image, mime: 'image/png' }],
};

test('every room command accepts its valid shape and rejects a wrong one', () => {
  for (const [command, [valid, invalid]] of Object.entries(cases)) {
    assert.equal(ok(command, valid).ok, true, command);
    bad(command, invalid);
  }
});

test('responses over the per-command limit are rejected', () => {
  assert.equal(responseLimit('getVisibleChats'), 65536);
  assert.equal(responseLimit('getRoomMessages'), 262144);
  assert.equal(responseLimit('getRoomImage'), 921600);
  assert.equal(responseLimit('getWallpaper'), 262144);
  assert.equal(responseLimit('getLinkPreview'), 460800);
  bad('getRoomImage', { ...image, base64: 'A'.repeat(921600) });
  bad('getRoomMessages', { messages: Array.from({ length: 30 }, () => ({ ...message, text: '가'.repeat(9000) })), atStart: false, observedAt: '2026-10-30T01:00:00Z' });
});

test('write commands require readOnly false and the three base commands', () => {
  const hello = data => ok('hello', data);
  assert.deepEqual(hello({ readOnly: false, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'openRoom'] }).data.readOnly, false);
  assert.throws(() => hello({ readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'openRoom'] }), { code: 'INVALID_RESPONSE' });
  assert.throws(() => hello({ readOnly: true, capabilities: ['hello', 'getMockChats'] }), { code: 'INVALID_RESPONSE' });
});

test('params are required for room commands and forbidden for list commands', () => {
  assert.equal(COMMANDS.length, 23);
  assert.doesNotThrow(() => validateParams('getDiagnostics', undefined));
  const report = { hostVersion: '0.1.2', macOS: '26.5.1', kakaoVersion: null, trusted: true, captureAllowed: false, publicWindows: 0, serverWindows: 6 };
  assert.deepEqual(ok('getDiagnostics', report).data, report);
  bad('getDiagnostics', { ...report, title: '합성' });
  bad('getDiagnostics', { ...report, kakaoVersion: 3 });
  bad('getDiagnostics', { ...report, publicWindows: '0' });
  for (const kakaoPane of ['chatrooms', 'friends', 'more', 'unknown', null]) assert.deepEqual(ok('getDiagnostics', { ...report, kakaoPane }).data, { ...report, kakaoPane });
  bad('getDiagnostics', { ...report, kakaoPane: '친구' });
  bad('getDiagnostics', { ...report, kakaoPane: 1 });
  const full = { ...report, kakaoPane: 'chatrooms', kakaoLists: 'single', listShape: 'ok' };
  assert.deepEqual(ok('getDiagnostics', full).data, full);
  for (const listShape of ['heading', 'tables', 'structure', null]) assert.deepEqual(ok('getDiagnostics', { ...full, listShape }).data, { ...full, listShape });
  assert.deepEqual(ok('getDiagnostics', { ...full, kakaoLists: null }).data, { ...full, kakaoLists: null });
  bad('getDiagnostics', { ...full, kakaoLists: 'both' });
  bad('getDiagnostics', { ...full, listShape: '채팅 목록' });
  bad('getDiagnostics', { ...full, listShape: 'x'.repeat(40) });
  assert.doesNotThrow(() => validateParams('getChatLists', undefined));
  assert.throws(() => validateParams('getChatLists', {}), { code: 'INVALID_REQUEST' });
  for (const lists of ['split', 'single', null]) assert.deepEqual(ok('getChatLists', { lists }).data, { lists });
  bad('getChatLists', { lists: 'chats' });
  bad('getChatLists', { lists: 'single', tab: 'chats' });
  assert.doesNotThrow(() => validateParams('openAccessibilitySettings', undefined));
  assert.deepEqual(ok('openAccessibilitySettings', { opened: true }).data, { opened: true });
  assert.doesNotThrow(() => validateParams('claimHost', undefined));
  assert.deepEqual(ok('claimHost', { claimed: true }).data, { claimed: true });
  bad('claimHost', { claimed: false });
  assert.doesNotThrow(() => validateParams('hello', undefined));
  assert.doesNotThrow(() => validateParams('getChatPage', { offset: 36, limit: 20 }));
  for (const params of [undefined, { offset: -1, limit: 20 }, { offset: 0, limit: 0 }, { offset: 0, limit: 21 }, { offset: 1.5, limit: 20 }, { offset: 0 }]) {
    assert.throws(() => validateParams('getChatPage', params), { code: 'INVALID_REQUEST' });
  }
  assert.throws(() => validateParams('hello', {}), { code: 'INVALID_REQUEST' });
  assert.throws(() => validateParams('openRoom', undefined), { code: 'INVALID_REQUEST' });
  assert.throws(() => validateParams('openRoom', { chatId: 'visible-s-0', title: '합성', preview: null, time: null, titleRows: null, extra: 1 }), { code: 'INVALID_REQUEST' });
  assert.doesNotThrow(() => validateParams('openRoom', { chatId: 'visible-s-0', title: '합성', preview: '미리보기', time: null, titleRows: 2 }));
  assert.doesNotThrow(() => validateParams('openRoom', { chatId: 'visible-s-0', title: '합성', preview: null, time: null, titleRows: null }));
  for (const titleRows of [undefined, 0, -1, 1.5, '1']) {
    assert.throws(() => validateParams('openRoom', { chatId: 'visible-s-0', title: '합성', preview: null, time: null, titleRows }), { code: 'INVALID_REQUEST' });
  }
  assert.throws(() => validateParams('getRoomMessages', { roomToken: token, position: 'top' }), { code: 'INVALID_REQUEST' });
  assert.throws(() => validateParams('getLinkPreview', { url: 'file:///etc/hosts' }), { code: 'INVALID_REQUEST' });
  assert.doesNotThrow(() => validateParams('sendMessage', { roomToken: token, text: '😀'.repeat(10000), draftAtOpen: '', requestId: 'send-1' }));
  assert.throws(() => validateParams('sendMessage', { roomToken: token, text: '😀'.repeat(10001), draftAtOpen: '', requestId: 'send-1' }), { code: 'INVALID_REQUEST' });
  assert.throws(() => validateParams('stagePhoto', { roomToken: token, format: 'bmp', base64: 'AAAA' }), { code: 'INVALID_REQUEST' });
  assert.throws(() => validateParams('sendPhotos', { roomToken: token, stageIds: Array.from({ length: 11 }, (_, i) => `s-${i}`), requestId: 'p-1' }), { code: 'INVALID_REQUEST' });
});

test('a photo bundle carries each image with its place in the bundle', () => {
  const bundle = { ...message, kind: 'photo', text: null, imageId: 'img-1', itemId: 'img-1', width: 255, height: 255,
    images: [{ imageId: 'img-1', x: 0, y: 0, width: 127, height: 255 }, { imageId: 'img-2', x: 128, y: 0, width: 127, height: 127 }] };
  const data = { messages: [bundle], atStart: false, observedAt: '2026-10-30T01:00:00Z' };
  assert.equal(ok('getRoomMessages', data).ok, true);
  bad('getRoomMessages', { ...data, messages: [{ ...bundle, images: [{ imageId: 'img-1', x: -1, y: 0, width: 1, height: 1 }] }] });
  bad('getRoomMessages', { ...data, messages: [{ ...bundle, images: undefined }] });
});

test('opening the Screen Recording settings takes no params', () => {
  assert.doesNotThrow(() => validateParams('openCaptureSettings'));
  assert.doesNotThrow(() => validateParams('getWallpaper'));
  assert.throws(() => validateParams('getWallpaper', { screen: 1 }), { code: 'INVALID_REQUEST' });
  assert.throws(() => validateParams('openCaptureSettings', { pane: 'x' }), { code: 'INVALID_REQUEST' });
});

test('a newer host may say more than this extension knows', () => {
  const data = ok('hello', { readOnly: false, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'openRoom', 'futureCommand'], hostVersion: '1.2.3', minExtensionVersion: '1.0.0', futureKey: true }).data;
  assert.deepEqual(data.capabilities, ['hello', 'getMockChats', 'getVisibleChats', 'openRoom']);
  assert.equal(data.hostVersion, '1.2.3');
  assert.equal(data.minExtensionVersion, '1.0.0');
  assert.equal(ok('hello', { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats', 'futureWrite'] }).data.readOnly, true);
});

test('a hello with no versions, like an old host, reads as version zero', () => {
  const data = ok('hello', { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'] }).data;
  assert.equal(data.hostVersion, '0.0.0');
  assert.equal(data.minExtensionVersion, '0.0.0');
  assert.equal(ok('hello', { readOnly: true, capabilities: ['hello', 'getMockChats', 'getVisibleChats'], hostVersion: 'new', minExtensionVersion: 3 }).data.hostVersion, '0.0.0');
});

test('versions compare as numbers, part by part', () => {
  assert.equal(compareVersions('0.10.0', '0.9.9'), 1);
  assert.equal(compareVersions('1.0.0', '1.0.0'), 0);
  assert.equal(compareVersions('0.1.1', '0.1.2'), -1);
  assert.equal(compareVersions('nonsense', '0.0.1'), -1);
});

test('a host or an extension below the other side\'s minimum is named', () => {
  assert.equal(versionProblem({ hostVersion: MIN_HOST_VERSION, minExtensionVersion: '0.1.0' }, '0.1.0'), null);
  assert.equal(versionProblem({ hostVersion: '0.0.0', minExtensionVersion: '0.0.0' }, '9.9.9'), 'HOST_UPDATE_NEEDED');
  assert.equal(versionProblem({ hostVersion: '9.9.9', minExtensionVersion: '2.0.0' }, '1.9.9'), 'EXTENSION_UPDATE_NEEDED');
});

test('usage settings carry only consent and a known theme, and the reply only consent and the install ID', () => {
  assert.doesNotThrow(() => validateParams('setUsage', {}));
  assert.doesNotThrow(() => validateParams('setUsage', { consent: true, theme: 'terminal' }));
  for (const params of [undefined, { consent: 1 }, { theme: 'dark' }, { title: '합성' }, { consent: true, extra: 1 }]) {
    assert.throws(() => validateParams('setUsage', params), { code: 'INVALID_REQUEST' });
  }
  const reply = { consent: true, installId: '0f8e2c1a-1b2c-4d3e-8f90-112233445566' };
  assert.deepEqual(ok('setUsage', reply).data, reply);
  assert.deepEqual(ok('setUsage', { consent: null, installId: null }).data, { consent: null, installId: null });
  bad('setUsage', { ...reply, installId: 'not an id' });
  bad('setUsage', { ...reply, days: {} });
  bad('setUsage', { consent: 'yes', installId: null });
});

test('a tab switch names one of the two lists or none, and the reply says which list shows', () => {
  for (const tab of ['chats', 'openChats', null]) assert.doesNotThrow(() => validateParams('setChatTab', { tab }));
  for (const params of [undefined, {}, { tab: 'friends' }, { tab: 'chats', extra: 1 }]) {
    assert.throws(() => validateParams('setChatTab', params), { code: 'INVALID_REQUEST' });
  }
  assert.deepEqual(ok('setChatTab', { tab: 'openChats' }).data, { tab: 'openChats' });
  assert.deepEqual(ok('setChatTab', { tab: null }).data, { tab: null });
  bad('setChatTab', { tab: 'friends' });
  bad('setChatTab', { tab: 'chats', rows: 3 });
});

test('a reply carries the id of its quote; hosts before 0.1.13 send no such key', () => {
  const read = messages => ({ messages, atStart: false, observedAt: '2026-11-07T01:00:00Z' });
  assert.equal(ok('getRoomMessages', read([{ ...message, replyId: 'item-3' }])).ok, true);
  assert.equal(ok('getRoomMessages', read([{ ...message, replyId: null }])).ok, true);
  assert.equal(ok('getRoomMessages', read([message])).ok, true);
  bad('getRoomMessages', read([{ ...message, replyId: 'bad id!' }]));
  assert.ok(COMMANDS.includes('getRoomReply'));
  assert.doesNotThrow(() => validateParams('getRoomReply', { roomToken: token, itemId: 'item-3' }));
  assert.throws(() => validateParams('getRoomReply', { roomToken: token }));
});

test('a channel card says its buttons are only in KakaoTalk', () => {
  const read = messages => ({ messages, atStart: false, observedAt: '2026-11-07T01:00:00Z' });
  assert.equal(ok('getRoomMessages', read([{ ...message, replyId: null, buttons: true, itemId: 'item-4' }])).ok, true);
  assert.equal(ok('getRoomMessages', read([{ ...message, buttons: false }])).ok, true);
  bad('getRoomMessages', read([{ ...message, buttons: 'yes' }]));
});
