// Native protocol v1: command list, request params and response shapes for both directions.
export const HOST_NAME = 'com.sidechat.host';
export const BASE_COMMANDS = ['hello', 'getMockChats', 'getVisibleChats'];
const LIST_COMMANDS = ['getChatPage'];
const ROOM_COMMANDS = ['openRoom', 'getRoomMessages', 'getRoomImage', 'getRoomDate', 'getRoomReply', 'showInKakao', 'getLinkPreview', 'sendMessage', 'stagePhoto', 'sendPhotos', 'closeRoom'];
const WRITE_COMMANDS = new Set(['getChatPage', 'openRoom', 'showInKakao', 'sendMessage', 'stagePhoto', 'sendPhotos', 'closeRoom', 'setChatTab']);
const UTILITY_COMMANDS = ['openCaptureSettings', 'getWallpaper', 'claimHost', 'openAccessibilitySettings', 'getDiagnostics'];
// Touches only Sidechat's own usage file (spec 7.10).
const USAGE_COMMANDS = ['setUsage'];
// Picks which of KakaoTalk's two chat lists shows, or gives KakaoTalk its own back (spec 7.15).
const TAB_COMMANDS = ['setChatTab'];
// Reads whether KakaoTalk keeps open chats in their own list or in the one chat list (spec 7.17).
const LIST_SHAPE_COMMANDS = ['getChatLists'];
export const COMMANDS = [...BASE_COMMANDS, ...LIST_COMMANDS, ...ROOM_COMMANDS, ...UTILITY_COMMANDS, ...USAGE_COMMANDS, ...TAB_COMMANDS, ...LIST_SHAPE_COMMANDS];
const REQUEST_ID = /^[A-Za-z0-9_-]{1,64}$/;
const MOCK_IDS = new Set(['mock-1', 'mock-2', 'mock-3']);
const VERSION = /^\d+\.\d+\.\d+$/;
const ISO_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/;
const MESSAGE_KINDS = new Set(['text', 'photo', 'video', 'emoticon', 'file', 'system', 'date', 'unknown']);
const PHOTO_FORMATS = new Set(['jpeg', 'png', 'heic', 'gif', 'webp']);
const THEMES = new Set(['glass', 'terminal']);
const TABS = new Set(['chats', 'openChats']);
const PANES = new Set(['chatrooms', 'friends', 'more', 'unknown']);
const LISTS = new Set(['split', 'single']);
// Where the host's list check stopped: a fixed lowercase word.
const SHAPE = /^[a-z]{1,16}$/;
// Fields newer hosts add to the diagnostics; older ones leave them out.
const DIAGNOSTIC_EXTRAS = ['kakaoPane', 'kakaoLists', 'listShape'];
const isTab = (value, nullable = true) => (nullable && value === null) || TABS.has(value);
const INSTALL_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export const MIN_HOST_VERSION = '0.1.2';
export const MAX_PAGE_ROOMS = 20;
export const MAX_TEXT = 10000;
export const MAX_SMALL_REQUEST = 65536;
export const MAX_PHOTO_REQUEST = 29360128;
const LIMITS = { getRoomMessages: 262144, getRoomImage: 921600, getLinkPreview: 460800, getWallpaper: 262144 };

export class BridgeError extends Error {
  constructor(code) {
    super(code);
    this.name = 'BridgeError';
    this.code = code;
  }
}

// Chrome explains a lost host in English prose; only which case it was leaves here.
export function disconnectCode(reason) {
  if (/not found/i.test(reason ?? '')) return 'HOST_MISSING';
  return /forbidden/i.test(reason ?? '') ? 'HOST_FORBIDDEN' : 'DISCONNECTED';
}

export function responseLimit(command) { return LIMITS[command] ?? 65536; }

// The host answers one request at a time; a send can hold it for about 6 s while it confirms, so anything
// queued behind it waits longer than the port default. Link previews run apart but may take up to 5 s.
const TIMEOUTS = {
  getLinkPreview: 8000, setChatTab: 15000, getChatLists: 15000, getVisibleChats: 15000, getChatPage: 15000, openRoom: 15000, getRoomMessages: 15000, getRoomImage: 15000, getRoomDate: 15000, getRoomReply: 15000,
  showInKakao: 15000, closeRoom: 15000, sendMessage: 15000, stagePhoto: 15000, sendPhotos: 20000,
};
export function requestTimeout(command, base) { return Math.max(base, TIMEOUTS[command] ?? 0); }

function invalid() { throw new BridgeError('INVALID_RESPONSE'); }
function badRequest() { throw new BridgeError('INVALID_REQUEST'); }

function objectWithKeys(value, keys) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    && Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key));
}
function boundedText(value, maximum, nullable = false) {
  return (nullable && value === null) || (typeof value === 'string' && value.length <= maximum);
}
// Message text limits count code points, matching the host.
function codePoints(value, maximum, { nullable = false, allowEmpty = true } = {}) {
  if (nullable && value === null) return true;
  if (typeof value !== 'string') return false;
  const count = [...value].length;
  return count <= maximum && (allowEmpty || count > 0);
}
const isId = value => typeof value === 'string' && REQUEST_ID.test(value);
const isCount = (value, nullable = true) => (nullable && value === null) || (Number.isSafeInteger(value) && value >= 0);
const isSize = value => Number.isSafeInteger(value) && value > 0;
const isImage = value => objectWithKeys(value, ['mime', 'base64', 'width', 'height']) && value.mime === 'image/jpeg'
  && typeof value.base64 === 'string' && /^[A-Za-z0-9+/]+={0,2}$/.test(value.base64) && isSize(value.width) && isSize(value.height);
const isHttpUrl = value => typeof value === 'string' && value.length <= 2048 && /^https?:\/\//i.test(value);

const PARAMS = {
  getChatPage: p => objectWithKeys(p, ['offset', 'limit']) && isCount(p.offset, false)
    && isSize(p.limit) && p.limit <= MAX_PAGE_ROOMS,
  openRoom: p => objectWithKeys(p, ['chatId', 'title', 'preview', 'time', 'titleRows']) && codePoints(p.chatId, 128, { allowEmpty: false }) && codePoints(p.title, 500, { allowEmpty: false })
    && codePoints(p.preview, 4000, { nullable: true }) && codePoints(p.time, 100, { nullable: true }) && (p.titleRows === null || isSize(p.titleRows)),
  getRoomMessages: p => objectWithKeys(p, ['roomToken', 'position']) && isId(p.roomToken) && ['bottom', 'older'].includes(p.position),
  getRoomImage: p => objectWithKeys(p, ['roomToken', 'imageId']) && isId(p.roomToken) && isId(p.imageId),
  showInKakao: p => objectWithKeys(p, ['roomToken', 'itemId']) && isId(p.roomToken) && isId(p.itemId),
  getRoomDate: p => objectWithKeys(p, ['roomToken', 'itemId']) && isId(p.roomToken) && isId(p.itemId),
  getRoomReply: p => objectWithKeys(p, ['roomToken', 'itemId']) && isId(p.roomToken) && isId(p.itemId),
  getLinkPreview: p => objectWithKeys(p, ['url']) && isHttpUrl(p.url),
  sendMessage: p => objectWithKeys(p, ['roomToken', 'text', 'draftAtOpen', 'requestId']) && isId(p.roomToken)
    && codePoints(p.text, MAX_TEXT, { allowEmpty: false }) && codePoints(p.draftAtOpen, MAX_TEXT) && isId(p.requestId),
  stagePhoto: p => objectWithKeys(p, ['roomToken', 'format', 'base64']) && isId(p.roomToken) && PHOTO_FORMATS.has(p.format)
    && typeof p.base64 === 'string' && p.base64.length > 0 && p.base64.length <= MAX_PHOTO_REQUEST,
  sendPhotos: p => objectWithKeys(p, ['roomToken', 'stageIds', 'requestId']) && isId(p.roomToken) && isId(p.requestId)
    && Array.isArray(p.stageIds) && p.stageIds.length >= 1 && p.stageIds.length <= 10 && p.stageIds.every(isId) && new Set(p.stageIds).size === p.stageIds.length,
  closeRoom: p => objectWithKeys(p, ['roomToken', 'draft']) && isId(p.roomToken) && codePoints(p.draft, MAX_TEXT),
  setChatTab: p => objectWithKeys(p, ['tab']) && isTab(p.tab),
  setUsage: p => p !== null && typeof p === 'object' && !Array.isArray(p) && Object.keys(p).every(key => key === 'consent' || key === 'theme')
    && (!Object.hasOwn(p, 'consent') || typeof p.consent === 'boolean') && (!Object.hasOwn(p, 'theme') || THEMES.has(p.theme)),
};

export function validateParams(command, params) {
  if (!COMMANDS.includes(command)) throw new BridgeError('UNSUPPORTED_COMMAND');
  const check = PARAMS[command];
  if (!check) { if (params !== undefined) badRequest(); return; }
  if (!check(params)) badRequest();
}

const isPlacedImage = i => objectWithKeys(i, ['imageId', 'x', 'y', 'width', 'height']) && isId(i.imageId)
  && isCount(i.x, false) && isCount(i.y, false) && isSize(i.width) && isSize(i.height);

// replyId and buttons came with 0.1.13 hosts; older ones leave them out.
const MESSAGE_KEYS = ['kind', 'mine', 'sender', 'time', 'text', 'unreadCount', 'imageId', 'itemId', 'width', 'height', 'urls', 'images'];
const NEWER_MESSAGE_KEYS = ['replyId', 'buttons'];
function isMessage(m) {
  const newer = m !== null && typeof m === 'object' ? NEWER_MESSAGE_KEYS.filter(key => Object.hasOwn(m, key)) : [];
  return objectWithKeys(m, [...MESSAGE_KEYS, ...newer]) && (m.replyId === undefined || m.replyId === null || isId(m.replyId))
    && (m.buttons === undefined || typeof m.buttons === 'boolean')
    && Array.isArray(m.images) && m.images.length <= 20 && m.images.every(isPlacedImage)
    && MESSAGE_KINDS.has(m.kind) && typeof m.mine === 'boolean' && boundedText(m.sender, 500, true) && boundedText(m.time, 100, true)
    && codePoints(m.text, MAX_TEXT, { nullable: true }) && isCount(m.unreadCount) && (m.imageId === null || isId(m.imageId))
    && (m.itemId === null || isId(m.itemId)) && (m.width === null || isSize(m.width)) && (m.height === null || isSize(m.height))
    && Array.isArray(m.urls) && m.urls.length <= 20 && m.urls.every(isHttpUrl);
}

const DATA = {
  openRoom: d => objectWithKeys(d, ['roomToken', 'title', 'members', 'draft']) && isId(d.roomToken) && boundedText(d.title, 500)
    && isCount(d.members) && codePoints(d.draft, MAX_TEXT),
  getRoomMessages: d => objectWithKeys(d, ['messages', 'atStart', 'observedAt']) && Array.isArray(d.messages) && d.messages.length <= 400
    && d.messages.every(isMessage) && typeof d.atStart === 'boolean' && typeof d.observedAt === 'string' && ISO_TIME.test(d.observedAt),
  getRoomImage: isImage,
  showInKakao: d => objectWithKeys(d, ['shown']) && d.shown === true,
  getRoomDate: d => objectWithKeys(d, ['text']) && typeof d.text === 'string' && d.text.length > 0 && d.text.length <= 100,
  // Whom a reply answers and what it quotes, as read from its bubble (spec 7.26); at least one of the two.
  getRoomReply: d => objectWithKeys(d, ['to', 'quote']) && boundedText(d.to, 200, true) && boundedText(d.quote, 300, true) && (Boolean(d.to) || Boolean(d.quote)),
  getLinkPreview: d => objectWithKeys(d, ['url', 'title', 'description', 'siteName', 'image']) && isHttpUrl(d.url)
    && boundedText(d.title, 500, true) && boundedText(d.description, 2000, true) && boundedText(d.siteName, 200, true)
    && (d.image === null || isImage(d.image)),
  sendMessage: d => objectWithKeys(d, ['status', 'draft']) && ['sent', 'unconfirmed', 'draftChanged'].includes(d.status)
    && (d.status === 'draftChanged' ? codePoints(d.draft, MAX_TEXT) : d.draft === null),
  stagePhoto: d => objectWithKeys(d, ['stageId']) && isId(d.stageId),
  sendPhotos: d => objectWithKeys(d, ['status']) && ['sent', 'unconfirmed'].includes(d.status),
  closeRoom: d => objectWithKeys(d, ['closed']) && d.closed === true,
  openCaptureSettings: d => objectWithKeys(d, ['opened']) && d.opened === true,
  claimHost: d => objectWithKeys(d, ['claimed']) && d.claimed === true,
  openAccessibilitySettings: d => objectWithKeys(d, ['opened']) && d.opened === true,
  // kakaoPane came with 0.1.5 hosts, kakaoLists and listShape with 0.1.6; older ones leave them out.
  getDiagnostics: d => d !== null && typeof d === 'object'
    && objectWithKeys(d, ['hostVersion', 'macOS', 'kakaoVersion', 'trusted', 'captureAllowed', 'publicWindows', 'serverWindows', ...DIAGNOSTIC_EXTRAS.filter(key => Object.hasOwn(d, key))])
    && (!Object.hasOwn(d, 'kakaoPane') || d.kakaoPane === null || PANES.has(d.kakaoPane))
    && (!Object.hasOwn(d, 'kakaoLists') || d.kakaoLists === null || LISTS.has(d.kakaoLists))
    && (!Object.hasOwn(d, 'listShape') || d.listShape === null || (typeof d.listShape === 'string' && SHAPE.test(d.listShape)))
    && boundedText(d.hostVersion, 32) && boundedText(d.macOS, 32) && boundedText(d.kakaoVersion, 32, true) && typeof d.trusted === 'boolean'
    && typeof d.captureAllowed === 'boolean' && isCount(d.publicWindows, false) && isCount(d.serverWindows, false),
  getWallpaper: isImage,
  setChatTab: d => objectWithKeys(d, ['tab']) && isTab(d.tab),
  getChatLists: d => objectWithKeys(d, ['lists']) && (d.lists === null || LISTS.has(d.lists)),
  setUsage: d => objectWithKeys(d, ['consent', 'installId']) && (d.consent === null || typeof d.consent === 'boolean')
    && (d.installId === null || (typeof d.installId === 'string' && INSTALL_ID.test(d.installId))),
};

const versionOf = value => (typeof value === 'string' && VERSION.test(value) ? value : '0.0.0');

export function compareVersions(a, b) {
  const [left, right] = [a, b].map(value => versionOf(value).split('.').map(Number));
  const part = left.findIndex((number, index) => number !== right[index]);
  if (part < 0) return 0;
  return left[part] < right[part] ? -1 : 1;
}

export function versionProblem({ hostVersion, minExtensionVersion }, extensionVersion) {
  if (compareVersions(hostVersion, MIN_HOST_VERSION) < 0) return 'HOST_UPDATE_NEEDED';
  return compareVersions(extensionVersion, minExtensionVersion) < 0 ? 'EXTENSION_UPDATE_NEEDED' : null;
}

// A newer host may know more, so extra keys and commands are left out instead of refused.
function validateHello(data) {
  if (data === null || typeof data !== 'object' || Array.isArray(data) || typeof data.readOnly !== 'boolean' || !Array.isArray(data.capabilities)) invalid();
  const capabilities = new Set(data.capabilities);
  if (capabilities.size !== data.capabilities.length || !BASE_COMMANDS.every(c => capabilities.has(c))) invalid();
  if (data.readOnly !== !data.capabilities.some(c => WRITE_COMMANDS.has(c))) invalid();
  return { readOnly: data.readOnly, capabilities: data.capabilities.filter(c => COMMANDS.includes(c)), hostVersion: versionOf(data.hostVersion), minExtensionVersion: versionOf(data.minExtensionVersion) };
}

function validateList(data, command) {
  const source = command === 'getMockChats' ? 'mock' : 'kakao-visible';
  const page = command === 'getChatPage';
  // A host the panel told its tab says which list a read shows.
  const tabbed = data !== null && typeof data === 'object' && Object.hasOwn(data, 'tab');
  if (!objectWithKeys(data, ['source', 'chats', 'observedAt', 'partial', 'firstRow', 'rowCount', ...(page ? ['nextRow'] : []), ...(tabbed ? ['tab'] : [])]) || data.source !== source
    || (tabbed && !isTab(data.tab))
    || data.partial !== true || !Array.isArray(data.chats) || data.chats.length > 100
    || !isCount(data.firstRow, false) || !isCount(data.rowCount, false) || (page && !isCount(data.nextRow, false))
    || typeof data.observedAt !== 'string' || !ISO_TIME.test(data.observedAt)
    || !Number.isFinite(Date.parse(data.observedAt))) invalid();
  const ids = new Set();
  const chats = data.chats.map(chat => {
    if (!objectWithKeys(chat, ['id', 'title', 'preview', 'time', 'unreadCount', 'isSelf'])
      || !boundedText(chat.id, 128) || !chat.id.length || ids.has(chat.id)
      || (source === 'mock' && !MOCK_IDS.has(chat.id))
      || !boundedText(chat.title, 500) || !boundedText(chat.preview, 4000, true)
      || !boundedText(chat.time, 100, true) || typeof chat.isSelf !== 'boolean'
      || !(chat.unreadCount === null || (Number.isSafeInteger(chat.unreadCount) && chat.unreadCount >= 0))) invalid();
    ids.add(chat.id);
    return { id: chat.id, title: chat.title, preview: chat.preview, time: chat.time, unreadCount: chat.unreadCount, isSelf: chat.isSelf };
  });
  return { source, chats, observedAt: data.observedAt, partial: true, firstRow: data.firstRow, rowCount: data.rowCount, ...(page ? { nextRow: data.nextRow } : {}), ...(tabbed ? { tab: data.tab } : {}) };
}

export function validateResponse(message, request) {
  if (!COMMANDS.includes(request.command)) throw new BridgeError('UNSUPPORTED_COMMAND');
  if (!REQUEST_ID.test(request.id) || !message || message.version !== 1 || message.id !== request.id || typeof message.ok !== 'boolean') invalid();
  let size;
  try { size = new TextEncoder().encode(JSON.stringify(message)).length; } catch { invalid(); }
  if (size > responseLimit(request.command)) invalid();
  if (!message.ok) {
    if (!objectWithKeys(message, ['version', 'id', 'ok', 'error'])
      || !objectWithKeys(message.error, ['code', 'message'])
      || typeof message.error.code !== 'string' || !/^[A-Z_]{1,64}$/.test(message.error.code)
      || !boundedText(message.error.message, 500)) invalid();
    return { ok: false, code: message.error.code };
  }
  if (!objectWithKeys(message, ['version', 'id', 'ok', 'data'])) invalid();
  if (request.command === 'hello') return { ok: true, data: validateHello(message.data) };
  if (BASE_COMMANDS.includes(request.command) || LIST_COMMANDS.includes(request.command)) return { ok: true, data: validateList(message.data, request.command) };
  if (!DATA[request.command](message.data)) invalid();
  return { ok: true, data: message.data };
}
