import { NativeBridge } from './bridge.mjs';
import { SidechatModel } from './model.mjs';
import { RoomModel } from './room-model.mjs';
import { createKakaoAdapter } from './kakao-adapter.mjs';
import { shouldSend } from './compose.mjs';
import { element, renderList } from './view-list.mjs';
import { errorHelp } from './errors.mjs';
import { diagnosticText } from './diagnostics.mjs';
import { fitBubbles, renderThread, renderTray } from './view-room.mjs';
import { renderTerminal } from './terminal-view.mjs';
import { otherTheme, readTheme, saveTheme, themeLabel } from './theme.mjs';
import { reportUsage } from './usage.mjs';
import { askForPicture, backdropPlacement, panelOrigin, readSavedPicture, savePicture } from './backdrop.mjs';
import { forgetLastRoom, readCachedList, readCachedRoom, readLive, readTab, resume, saveCachedList, saveCachedRoom, saveDraft, saveLastRoom, saveLive, saveTab } from './resume.mjs';
import { titleRows } from './chat-index.mjs';

const $ = id => document.getElementById(id);
const chromeApi = globalThis.chrome;
// The web preview has no native host, and only it loads the samples.
const isPreview = !chromeApi?.runtime?.connectNative;
const samples = isPreview ? await Promise.all([import('./mock-data.mjs'), import('./mock-room.mjs')]) : null;
const bridge = new NativeBridge({
  connectNative: name => chromeApi.runtime.connectNative(name),
  consumeLastError: () => chromeApi?.runtime?.lastError?.message,
});
const manifest = chromeApi?.runtime?.getManifest?.();
const model = new SidechatModel({ bridge, extensionVersion: manifest?.version, sampleChats: samples?.[0].offlineMockChats, tab: readTab(localStorage) });
const kakao = createKakaoAdapter(bridge);
const mock = samples?.[1].createMockAdapter();
const activeAdapter = () => (model.state.source === 'mock' ? mock : kakao);
const roomAdapter = Object.fromEntries(Object.keys(kakao).map(name => [name, (...args) => activeAdapter()[name](...args)]));
const room = new RoomModel({ adapter: roomAdapter, listModel: model });
const session = chromeApi?.storage?.session;

const jumpNotices = { finding: '원글을 찾고 있어요.', missing: '원글을 찾지 못했어요. 더 지난 메시지이거나 지워졌을 수 있어요.' };
const attachErrors = { type: '사진만 보낼 수 있어요. (JPEG·PNG·HEIC·GIF·WebP)', size: '사진은 한 장에 20MB까지 보낼 수 있어요.', count: '한 번에 10장까지 보낼 수 있어요.' };
const bannerActions = {
  accessibility: ['손쉬운 사용 설정 열기', () => { void bridge.request('openAccessibilitySettings').catch(() => {}); }],
  reconnect: ['다시 연결', () => { void connect(); }],
};

// Drawn from the code alone, and only when it changes, so a read every two seconds cannot take a button away mid-press.
function showError(banner, code, { actions = false } = {}) {
  if ((banner.dataset.code ?? '') === (code ?? '')) return;
  banner.dataset.code = code ?? '';
  banner.hidden = !code;
  banner.replaceChildren();
  if (!code) return;
  const help = errorHelp(code, { store: Boolean(manifest?.update_url) });
  banner.append(element('span', null, help.text));
  const action = actions && bannerActions[help.action];
  if (!action) return;
  const button = element('button', 'banner-action', action[0]);
  button.type = 'button';
  button.addEventListener('click', action[1]);
  banner.append(button);
}

const LIST_STEP = 60;
const count = number => number.toLocaleString('ko-KR');
const TAB_NAMES = { chats: '채팅', openChats: '오픈채팅' };

let query = '';
let listLimit = LIST_STEP;
let unavailableChat = null;
let lastFirstKey = null;
let keptChat = null;
let theme = readTheme(localStorage);
// The host's answer to setUsage while connected; null when unknown or not connected.
let usage = null;
let usageAsked = false;
const openedPhotos = new Set();

function applyTheme() {
  document.documentElement.dataset.theme = theme;
  for (const button of document.querySelectorAll('.theme-toggle')) {
    button.querySelector('.theme-label').textContent = themeLabel(theme);
    button.title = `${themeLabel(otherTheme(theme))} 테마로 바꾸기`;
  }
}

const canOpenRooms = () => model.state.source === 'mock' || (model.state.connection === 'connected' && model.state.capabilities.includes('openRoom'));

function showRoom(on) {
  $('panel').classList.toggle('is-room', on);
  $('view-list').inert = on;
  $('view-room').inert = !on;
}

// Which kept room the open room is saved under; rooms are told by name, as ids change with every connection.
let roomKey = null;
const keyOf = chat => `${chat.isSelf ? 'self' : 'room'}:${chat.title}`;

// `ready` is the connection still being made when the panel comes back to a room.
async function openChat(chat, ready) {
  stuckToBottom = true;
  lastScrollTop = 0;
  showRoom(true);
  if (!ready && !canOpenRooms()) {
    unavailableChat = chat;
    renderRoom(room.state);
    return undefined;
  }
  unavailableChat = null;
  if (model.state.source !== 'mock') void saveLastRoom(session, chat);
  requestAnimationFrame(() => $('message').focus({ preventScroll: true }));
  const draft = keptChat?.title === chat.title && keptChat.isSelf === chat.isSelf ? keptChat.draft : chat.draft;
  keptChat = null;
  const { chats, synced } = model.state;
  // What this room showed last time comes first (2026-11-26 user request).
  roomKey = model.state.source === 'mock' ? null : keyOf(chat);
  const kept = roomKey ? await readCachedRoom(session, roomKey) : null;
  return room.open({ ...chat, draft, titleRows: titleRows(chats, chat.title, synced) }, ready, kept).then(result => {
    // KakaoTalk already has a window with this name open; only the whole list can tell whether the name is unique.
    if (room.state.error === 'ROOM_LIST_PENDING') model.loadAll();
    return result;
  });
}

async function connect() {
  await model.connect();
  if (model.state.connection === 'connected') saveLive(localStorage, true);
}

function openLink(url) {
  if (chromeApi?.tabs?.create) chromeApi.tabs.create({ url });
  else window.open(url, '_blank', 'noopener');
}

async function syncUsage(params) {
  const reply = await reportUsage(bridge, model.state.capabilities, params);
  if (reply && model.state.connection === 'connected') usage = reply;
}

function renderListView(state) {
  const visible = state.source !== 'mock';
  const connected = state.connection === 'connected';
  // Once per connection the panel reports its theme and learns the install ID for 진단 복사. Usage is turned on or
  // off in the Sidechat app, not here (2026-11-04 user decision).
  if (connected && visible && !usageAsked) { usageAsked = true; void syncUsage({ theme }); }
  if (!connected) { usageAsked = false; usage = null; }
  // The list is read a page at a time as the reader goes down it (spec 7.20); `paging` is a page on its way.
  const syncing = visible && connected && state.paging;
  $('source-label').textContent = visible ? '카카오톡' : '샘플 대화';
  $('conn-dot').classList.toggle('off', !connected);
  $('conn-sub').textContent = state.connection === 'connecting' ? '연결 중' : connected ? '연결됨' : '연결 안 됨';
  // With open chats kept in the one chat list there is nothing to pick, so the toggle row goes (spec 7.17).
  document.querySelector('.p-header.list').hidden = visible && connected && state.lists === 'single';
  for (const button of document.querySelectorAll('.tab')) {
    button.setAttribute('aria-pressed', String(button.dataset.tab === state.tab));
    button.disabled = !model.canSwitchTabs;
    button.title = model.canSwitchTabs || !connected ? '' : '보조 프로그램을 업데이트하면 오픈채팅도 볼 수 있어요';
  }
  $('list-name').textContent = TAB_NAMES[state.tab];
  $('refresh').disabled = state.loading || (visible && !connected);
  showError($('list-error'), state.error, { actions: true });
  $('list-caption').textContent = !visible ? '직접 만든 예시' : syncing ? `${count(state.chats.length)}개 읽는 중` : state.synced ? '전체 목록' : '카카오톡 목록';
  // A room picked from the kept list while the panel connects opens once the connection is made.
  const found = renderList($('rows'), state.chats, { query, limit: listLimit, onOpen: chat => openChat(chat, state.connection === 'connecting' ? connecting : undefined) });
  $('list-more').hidden = !(syncing && !query && found > 0);
  // A list too short to scroll asks for the next page itself, after this render.
  const body = $('list-body');
  if (visible && connected && !query && found > 0 && body.scrollHeight - body.clientHeight < 400) queueMicrotask(() => model.loadMore());
  $('chat-count').textContent = count(state.rowCount ?? state.chats.length);
  $('empty-list').hidden = found > 0;
  $('empty-list').textContent = state.chats.length && query ? (syncing ? '아직 목록을 읽는 중이에요. 찾으면 바로 보여 줘요.' : '찾는 채팅방이 없어요.')
    : state.loading ? '목록을 가져오고 있어요.'
    : !visible ? (state.tab === 'openChats' ? '오픈채팅 샘플이 없어요.' : '샘플 대화를 다시 보려면 새로고침을 눌러 주세요.')
    : connected ? '목록을 가져오고 있어요.' : '연결하면 카카오톡 채팅 목록을\n실시간으로 보여줘요.';
}

// Photos and date labels come from captures of KakaoTalk one at a time, so only those in view (and a screen around
// them) are asked for, and one that scrolls away before its turn waits.
const inView = new Set();
const loaders = new WeakMap();
const seen = new IntersectionObserver(entries => {
  for (const entry of entries) {
    const loader = loaders.get(entry.target);
    if (!loader) continue;
    for (const key of loader.keys) { if (entry.isIntersecting) inView.add(key); else inView.delete(key); }
    if (entry.isIntersecting) loader.load();
  }
}, { root: $('thread-body'), rootMargin: '300px 0px' });
const wanted = key => () => inView.has(key);

// The thread stays on its newest message until the reader scrolls up, even as photos and cards arrive and grow.
// Growth below the view fires scroll events too, so only a move up lets go of the bottom.
let stuckToBottom = true;
let lastScrollTop = 0;
const toBottom = () => { const body = $('thread-body'); body.scrollTop = body.scrollHeight; };
new ResizeObserver(() => { if (stuckToBottom && $('panel').classList.contains('is-room')) toBottom(); }).observe($('thread'));
// A wider or narrower panel wraps the texts again, so the bubbles are fitted again.
let threadWidth = 0;
new ResizeObserver(([entry]) => {
  const width = Math.round(entry.contentRect.width);
  if (width === threadWidth) return;
  threadWidth = width;
  if (theme !== 'terminal') fitBubbles($('thread'));
}).observe($('thread-body'));

// The message a tap on a reply's quote went to stays marked for a moment, through the redraws that come meanwhile.
const FOUND_MS = 1600;
let found = null;
const messageKey = m => JSON.stringify([m.mine, m.sender, m.time, m.text]);
function markFound(state) {
  if (!found) return null;
  const elapsed = Date.now() - found.at;
  if (elapsed >= FOUND_MS) { found = null; return null; }
  const index = state.messages.findIndex(m => messageKey(m) === found.key);
  const node = index >= 0 ? $('thread').querySelector(`[data-at="${index}"]`) : null;
  if (node) { node.style.animationDelay = `-${elapsed}ms`; node.classList.add('found'); }
  return node;
}
async function jumpToQuoted(replyId) {
  const index = await room.findQuoted(replyId);
  const message = index >= 0 ? room.state.messages[index] : null;
  if (!message) return;
  found = { key: messageKey(message), at: Date.now() };
  const node = markFound(room.state);
  if (!node) return;
  stuckToBottom = false;
  node.scrollIntoView({ block: 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
}

function renderRoom(state) {
  const body = $('thread-body');
  const thread = $('thread');
  $('room-dot').classList.toggle('off', model.state.connection !== 'connected' && model.state.source !== 'mock');
  $('room-conn').textContent = model.state.source === 'mock' ? '샘플' : model.state.connection === 'connected' ? '연결됨' : '연결 안 됨';
  if (unavailableChat) {
    $('room-name').textContent = unavailableChat.title;
    $('room-members').textContent = '';
    const box = document.createElement('div');
    box.className = 'unavailable';
    const title = document.createElement('strong');
    title.textContent = '방 열기는 보조 프로그램을 업데이트한 뒤 쓸 수 있어요.';
    box.append(title, document.createTextNode(unavailableChat.preview ?? ''));
    thread.replaceChildren(box);
    showError($('room-error'), null);
    $('message').disabled = true;
    $('send').disabled = true;
    $('attach').disabled = true;
    return;
  }
  $('room-name').textContent = state.title;
  $('room-members').textContent = state.members ? String(state.members) : '';
  showError($('room-error'), state.error);
  $('older').hidden = !state.loadingOlder;
  const fromBottom = body.scrollHeight - body.scrollTop - body.clientHeight;
  const atBottom = stuckToBottom || fromBottom < 24;
  const firstKey = state.messages[0] ? JSON.stringify([state.messages[0].time, state.messages[0].text]) : null;
  const prepended = lastFirstKey !== null && firstKey !== lastFirstKey;
  const previousTop = body.scrollTop;
  const previousCount = thread.childElementCount;
  const handlers = {
    onImage: (id, retry) => void room.ensureImage(id, retry, wanted(`image:${id}`)),
    onPreview: url => void room.ensurePreview(url),
    onDate: itemId => void room.ensureDate(itemId, wanted(`date:${itemId}`)),
    onReply: replyId => void room.ensureReply(replyId, wanted(`reply:${replyId}`)),
    whenSeen: (node, keys, load) => { loaders.set(node, { keys, load }); seen.observe(node); },
    onShow: itemId => void room.showInKakao(itemId),
    onJump: replyId => void jumpToQuoted(replyId),
    onCaptureSettings: () => void room.openCaptureSettings(),
    onOpenLink: openLink,
    onChange: () => renderRoom(room.state),
  };
  seen.disconnect();
  if (theme === 'terminal') renderTerminal(thread, state, handlers, openedPhotos);
  else { renderThread(thread, state, handlers); fitBubbles(thread); }
  if (atBottom) toBottom();
  else if (prepended) body.scrollTop = body.scrollHeight - body.clientHeight - fromBottom;
  else body.scrollTop = previousTop;
  $('new-messages').hidden = atBottom || thread.childElementCount <= previousCount;
  lastFirstKey = firstKey;
  markFound(state);
  const editing = document.activeElement === $('message');
  if (!editing || $('message').value !== state.draft) {
    if ($('message').value !== state.draft) { $('message').value = state.draft; resizeComposer(); }
  }
  // While a kept thread shows, writing goes on; sending waits for KakaoTalk's first read.
  $('message').disabled = !state.canSend && !state.kept;
  $('attach').disabled = !state.canSend && !state.kept;
  // A message on its way does not hold the next one back; they go out in order (spec 7.21).
  $('send').disabled = !state.canSend || (!state.draft.trim() && !state.attachments.length);
  renderTray($('tray'), state.attachments, id => room.removeAttachment(id));
  const notice = state.attachError ? attachErrors[state.attachError] : state.draftNotice ? '카카오톡에서 입력 내용이 바뀌어 다시 채웠어요.'
    : state.replyJump ? jumpNotices[state.replyJump.status] : '';
  $('notice').hidden = !notice;
  $('notice').textContent = notice;
}

function resizeComposer() {
  const box = $('message');
  box.style.height = '20px';
  box.style.height = `${Math.min(box.scrollHeight - 24, 120)}px`;
}

$('source').hidden = !isPreview;
$('source').addEventListener('click', () => {
  model.setSource(model.state.source === 'mock' ? 'kakao-visible' : 'mock');
});
$('conn').addEventListener('click', async () => {
  if (model.state.connection === 'connected') {
    model.disconnect();
    saveLive(localStorage, false);
    void forgetLastRoom(session);
    return;
  }
  await connect();
});
$('refresh').addEventListener('click', () => { void model.refresh(); });
$('diagnose').addEventListener('click', async () => {
  const { connection, rowCount, error } = model.state;
  const host = connection === 'connected' ? await bridge.request('getDiagnostics').catch(() => null) : null;
  const text = diagnosticText({ extensionVersion: manifest?.version, theme, tab: model.state.tab, connection, rowCount, error, host, installId: usage?.installId, photos: room.photoStats });
  const copied = await navigator.clipboard.writeText(text).then(() => true, () => false);
  $('diagnose-label').textContent = copied ? '복사했어요' : '복사하지 못했어요';
  setTimeout(() => { $('diagnose-label').textContent = '진단 복사'; }, 1500);
});
for (const button of document.querySelectorAll('.tab')) {
  button.addEventListener('click', () => {
    if (button.dataset.tab === model.state.tab) return;
    saveTab(localStorage, button.dataset.tab);
    listLimit = LIST_STEP;
    $('list-body').scrollTop = 0;
    void model.setTab(button.dataset.tab);
  });
}
$('search').addEventListener('input', event => {
  query = event.target.value;
  listLimit = LIST_STEP;
  // A search looks through every room, so the rest of the list is read.
  if (query.trim()) model.loadAll();
  renderListView(model.state);
});
$('list-body').addEventListener('scroll', () => {
  const body = $('list-body');
  if (body.scrollHeight - body.scrollTop - body.clientHeight > 400) return;
  listLimit += LIST_STEP;
  if (!query) model.loadMore();
  renderListView(model.state);
});
for (const button of document.querySelectorAll('.theme-toggle')) {
  button.addEventListener('click', () => {
    theme = otherTheme(theme);
    saveTheme(localStorage, theme);
    applyTheme();
    if (usage) void syncUsage({ theme });
    void refreshPicture();
    if ($('panel').classList.contains('is-room')) renderRoom(room.state);
  });
}
$('back').addEventListener('click', () => {
  showRoom(false);
  unavailableChat = null;
  lastFirstKey = null;
  stuckToBottom = true;
  inView.clear();
  openedPhotos.clear();
  void forgetLastRoom(session);
  void room.close();
});
$('view-room').addEventListener('keydown', event => { if (event.key === 'Escape' && event.target !== $('message')) $('back').click(); });
$('message').addEventListener('input', event => { room.setDraft(event.target.value); resizeComposer(); });
$('message').addEventListener('keydown', event => {
  if (!shouldSend(event)) return;
  event.preventDefault();
  void room.send();
});
$('send').addEventListener('click', () => { void room.send(); });
$('attach').addEventListener('click', () => $('file').click());
$('file').addEventListener('change', event => { room.attach([...event.target.files]); event.target.value = ''; });
$('thread-body').addEventListener('scroll', () => {
  const body = $('thread-body');
  const atBottom = body.scrollHeight - body.scrollTop - body.clientHeight < 24;
  if (atBottom) stuckToBottom = true;
  else if (body.scrollTop < lastScrollTop - 1) stuckToBottom = false;
  lastScrollTop = body.scrollTop;
  if (atBottom) $('new-messages').hidden = true;
  // After the line above: loading older messages draws the room at once, and it must not pull the reader back down.
  if (body.scrollTop < 40) void room.loadOlder();
});
$('new-messages').addEventListener('click', () => { stuckToBottom = true; toBottom(); });

let dragDepth = 0;
const hasFiles = event => [...(event.dataTransfer?.types ?? [])].includes('Files');
$('view-room').addEventListener('dragenter', event => { if (!hasFiles(event) || !room.state.canSend) return; dragDepth++; $('drop').hidden = false; });
$('view-room').addEventListener('dragover', event => { if (hasFiles(event) && room.state.canSend) event.preventDefault(); });
$('view-room').addEventListener('dragleave', () => { dragDepth = Math.max(0, dragDepth - 1); if (!dragDepth) $('drop').hidden = true; });
$('view-room').addEventListener('drop', event => {
  if (!hasFiles(event)) return;
  event.preventDefault();
  dragDepth = 0;
  $('drop').hidden = true;
  if (room.state.canSend) room.attach([...event.dataTransfer.files]);
});

let picture = readSavedPicture(localStorage);
function placePicture() {
  if (!picture) return;
  const spot = backdropPlacement(picture, screen, panelOrigin(window));
  const image = $('backdrop-image');
  image.style.backgroundImage = `url("${picture.url}")`;
  for (const [name, value] of Object.entries({ width: spot.width, height: spot.height, x: spot.x, y: spot.y })) image.style.setProperty(`--picture-${name}`, `${value}px`);
  image.classList.add('ready');
}
// Each desktop can have its own picture, so it is asked for again whenever the panel comes back.
async function refreshPicture() {
  if (theme === 'terminal') return;
  try {
    const fresh = await askForPicture((name, request) => chromeApi.runtime.sendNativeMessage(name, request));
    if (!fresh) return;
    picture = fresh;
    savePicture(localStorage, picture);
    placePicture();
  } catch { /* No host, or an older one: the panel keeps what it has. */ }
}
placePicture();
void refreshPicture();
window.addEventListener('resize', placePicture);
document.addEventListener('visibilitychange', () => {
  const visible = document.visibilityState === 'visible';
  model.setActive(visible);
  room.setActive(visible);
  if (visible) { placePicture(); void refreshPicture(); }
});
window.addEventListener('pagehide', () => { room.dispose(); model.dispose(); }, { once: true });
model.subscribe(state => { renderListView(state); if ($('panel').classList.contains('is-room')) renderRoom(room.state); });
// What an open room shows is kept for the next time it opens, written again only when it changed.
let keptRoom = null;
room.subscribe(state => {
  if (!roomKey || state.status !== 'open' || state.kept || !state.messages.length) return;
  const ready = map => Object.keys(map).filter(id => map[id]?.status === 'ready').sort().join(',');
  const shown = JSON.stringify([roomKey, state.messages.slice(-60), ready(state.images), ready(state.dates), ready(state.replies)]);
  if (shown === keptRoom) return;
  keptRoom = shown;
  void saveCachedRoom(session, roomKey, state);
});
// The list read from KakaoTalk is kept for the next panel, which shows it at once (2026-11-26 user request); it is
// written again only when it changed.
let keptList = null;
model.subscribe(state => {
  if (state.source !== 'kakao-visible' || state.listOrigin !== 'host' || !state.chats.length) return;
  const list = JSON.stringify([state.tab, state.rowCount, state.chats.slice(0, 300)]);
  if (list === keptList) return;
  keptList = list;
  void saveCachedList(session, { tab: state.tab, chats: state.chats, rowCount: state.rowCount });
});
room.subscribe(renderRoom);
let keptDraft = null;
room.subscribe(state => {
  if (state.status !== 'open' || model.state.source === 'mock' || state.draft === keptDraft) return;
  keptDraft = state.draft;
  void saveDraft(session, state.draft);
});
applyTheme();
renderListView(model.state);
let connecting;
if (!isPreview && readLive(localStorage)) {
  // The list the last panel showed comes first, so the panel is ready at once; only a browser's first panel waits.
  const kept = await readCachedList(session);
  if (kept) model.showCached(kept);
  void resume({
    session,
    connect: () => (connecting = model.connect()),
    reopen: async (chat, connected) => {
      await openChat(chat, connected);
      return model.state.error === 'HOST_BUSY' ? { status: 'error', error: 'HOST_BUSY' } : room.state;
    },
    leave: () => $('back').click(),
    keep: (chat, code) => {
      keptChat = chat;
      showRoom(false);
      void room.close();
      model.showError(code);
      if (code === 'ROOM_LIST_PENDING') model.loadAll();
    },
  });
}
