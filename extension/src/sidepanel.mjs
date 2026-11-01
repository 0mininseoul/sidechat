import { NativeBridge } from './bridge.mjs';
import { SidechatModel } from './model.mjs';
import { RoomModel } from './room-model.mjs';
import { createKakaoAdapter } from './kakao-adapter.mjs';
import { shouldSend } from './compose.mjs';
import { renderList } from './view-list.mjs';
import { renderThread, renderTray } from './view-room.mjs';
import { prepareSidePanelOpener } from './panel-opener.mjs';
import { askForPicture, backdropPlacement, panelOrigin, readSavedPicture, savePicture } from './backdrop.mjs';
import { forgetLastRoom, readLive, resume, saveDraft, saveLastRoom, saveLive } from './resume.mjs';
import { titleRows } from './chat-index.mjs';

const $ = id => document.getElementById(id);
const chromeApi = globalThis.chrome;
// The web preview has no native host, and only it loads the samples.
const isPreview = !chromeApi?.runtime?.connectNative;
const samples = isPreview ? await Promise.all([import('./mock-data.mjs'), import('./mock-room.mjs')]) : null;
const bridge = new NativeBridge({
  connectNative: name => chromeApi.runtime.connectNative(name),
  consumeLastError: () => { void chromeApi?.runtime?.lastError; },
});
const manifest = chromeApi?.runtime?.getManifest?.();
const model = new SidechatModel({ bridge, extensionVersion: manifest?.version, sampleChats: samples?.[0].offlineMockChats });
const kakao = createKakaoAdapter(bridge);
const mock = samples?.[1].createMockAdapter();
const activeAdapter = () => (model.state.source === 'mock' ? mock : kakao);
const roomAdapter = Object.fromEntries(Object.keys(kakao).map(name => [name, (...args) => activeAdapter()[name](...args)]));
const room = new RoomModel({ adapter: roomAdapter, listModel: model });
const session = chromeApi?.storage?.session;

const errors = {
  CONNECT_FAILED: '보조 프로그램에 연결할 수 없어요. 설치 상태를 확인한 뒤 다시 연결해 주세요.',
  HOST_UPDATE_NEEDED: '보조 프로그램이 오래됐어요. 새 버전을 설치해 주세요.',
  EXTENSION_UPDATE_NEEDED: manifest?.update_url ? '확장이 오래됐어요. 확장 업데이트를 기다려 주세요.' : '확장이 오래됐어요. 확장 관리 화면에서 다시 불러와 주세요.',
  DISCONNECTED: '보조 프로그램과의 연결이 끊겼어요. 다시 연결해 주세요.',
  TIMEOUT: '응답 시간이 초과되어 연결을 종료했어요. 다시 연결해 주세요.',
  INVALID_RESPONSE: '응답 형식을 확인할 수 없어 연결을 종료했어요.',
  AX_NOT_TRUSTED: '손쉬운 사용 권한이 아직 허용되지 않았어요. macOS 설정에서 직접 허용해 주세요.',
  HOST_BUSY: '다른 창에서 사용 중이에요. 다 쓴 뒤 다시 연결해 주세요.',
  KAKAO_NOT_RUNNING: '실행 중인 카카오톡을 찾지 못했어요.',
  KAKAO_AMBIGUOUS: '카카오톡을 하나로 확인할 수 없어 멈췄어요.',
  WINDOW_UNAVAILABLE: '카카오톡 채팅 목록 창이 보이지 않아요. 창이 닫혀 있거나 최소화돼 있는지 확인해 주세요.',
  KAKAO_FULL_SCREEN: '전체 화면에서 카카오톡 창을 찾지 못했어요. 카카오톡 창이 열려 있는지 확인해 주세요.',
  LIST_UNAVAILABLE: '카카오톡 창에서 채팅 목록을 찾지 못했어요.',
  STRUCTURE_UNEXPECTED: '카카오톡 화면 구조를 확인할 수 없어 멈췄어요.',
  AX_TIMEOUT: '카카오톡 화면을 읽는 시간이 초과됐어요.',
  ORIGIN_DENIED: '이 확장의 연결이 허용되지 않았어요. 설치 정보를 확인해 주세요.',
  REQUEST_LIMIT: '요청 한도에 도달했어요. 연결을 끊은 뒤 다시 연결해 주세요.',
  RESPONSE_TOO_LARGE: '목록이 표시 가능한 크기를 넘었어요.',
  ROOM_CHANGED: '목록이 바뀌었어요. 다시 눌러 주세요.',
  ROOM_AMBIGUOUS: '같은 이름의 방이 여러 개라 열지 않았어요. 카카오톡에서 열어 주세요.',
  ROOM_LIST_PENDING: '같은 이름의 방이 있는지 확인하고 있어요. 목록을 다 읽은 뒤 다시 눌러 주세요.',
  ROOM_MISMATCH: '열었던 방과 창이 달라 보내지 않았어요. 목록에서 다시 열어 주세요.',
  ROOM_UNAVAILABLE: '카카오톡 방 창을 찾을 수 없어요. 목록에서 다시 열어 주세요.',
  ROOM_TOKEN_INVALID: '방 연결이 끝났어요. 목록에서 다시 열어 주세요.',
  TIME_FORMAT_UNSUPPORTED: '이 시각 표시는 아직 지원하지 않아요. 시스템 설정에서 24시간제를 끄면 쓸 수 있어요.',
  CAPTURE_DENIED: '사진을 보려면 화면 기록 권한이 필요해요.',
  FOCUS_GUARD: '카카오톡이 앞으로 나와서 동작을 멈췄어요.',
  KAKAO_INPUT_FOCUSED: '카카오톡 입력창에 포커스가 있어 방을 열지 않았어요. 카카오톡 채팅 목록을 한 번 눌러 주세요.',
  SEND_BUSY: '앞 메시지를 보내는 중이에요.',
  PHOTO_INVALID: '보낼 수 없는 사진이에요.',
  PHOTO_TOO_LARGE: '사진이 너무 커요. 한 장에 20MB까지 보낼 수 있어요.',
  REQUEST_TOO_LARGE: '보낼 내용이 너무 커요.',
};
const fallbackError = '보조 프로그램의 응답을 처리하지 못했어요. 연결 상태를 확인해 주세요.';
const attachErrors = { type: '사진만 보낼 수 있어요. (JPEG·PNG·HEIC·GIF·WebP)', size: '사진은 한 장에 20MB까지 보낼 수 있어요.', count: '한 번에 10장까지 보낼 수 있어요.' };
const message = code => (code ? errors[code] || fallbackError : '');

const LIST_STEP = 60;
const count = number => number.toLocaleString('ko-KR');

let query = '';
let listLimit = LIST_STEP;
let unavailableChat = null;
let lastFirstKey = null;
let keptChat = null;

const canOpenRooms = () => model.state.source === 'mock' || (model.state.connection === 'connected' && model.state.capabilities.includes('openRoom'));

function showRoom(on) {
  $('panel').classList.toggle('is-room', on);
  $('view-list').inert = on;
  $('view-room').inert = !on;
}

// `ready` is the connection still being made when the panel comes back to a room.
function openChat(chat, ready) {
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
  return room.open({ ...chat, draft, titleRows: titleRows(model.state.chats, chat.title, model.state.synced) }, ready);
}

function openLink(url) {
  if (chromeApi?.tabs?.create) chromeApi.tabs.create({ url });
  else window.open(url, '_blank', 'noopener');
}

function renderListView(state) {
  const visible = state.source !== 'mock';
  const connected = state.connection === 'connected';
  const syncing = visible && connected && state.capabilities.includes('getChatPage') && !state.synced;
  $('source-label').textContent = visible ? '카카오톡' : '샘플 대화';
  $('conn-dot').classList.toggle('off', !connected);
  $('conn-sub').textContent = state.connection === 'connecting' ? '연결 중' : connected ? '연결됨' : '연결 안 됨';
  $('live').hidden = !(visible && connected);
  $('refresh').disabled = state.loading || (visible && !connected);
  $('list-error').hidden = !state.error;
  $('list-error').textContent = message(state.error);
  $('list-caption').textContent = !visible ? '직접 만든 예시' : syncing ? `${count(state.chats.length)}개 읽는 중` : state.synced ? '전체 목록' : '카카오톡 목록';
  const found = renderList($('rows'), state.chats, { query, limit: listLimit, onOpen: openChat });
  $('chat-count').textContent = count(state.rowCount ?? state.chats.length);
  $('empty-list').hidden = found > 0;
  $('empty-list').textContent = state.chats.length && query ? (syncing ? '아직 목록을 읽는 중이에요. 찾으면 바로 보여 줘요.' : '찾는 채팅방이 없어요.')
    : state.loading ? '목록을 가져오고 있어요.'
    : !visible ? '샘플 대화를 다시 보려면 새로고침을 눌러 주세요.'
    : connected ? '목록을 가져오고 있어요.' : '연결하면 카카오톡 채팅 목록을\n실시간으로 보여줘요.';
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
    $('room-error').hidden = true;
    $('message').disabled = true;
    $('send').disabled = true;
    $('attach').disabled = true;
    return;
  }
  $('room-name').textContent = state.title;
  $('room-members').textContent = state.members ? String(state.members) : '';
  $('room-error').hidden = !state.error;
  $('room-error').textContent = message(state.error);
  $('older').hidden = !state.loadingOlder;
  const fromBottom = body.scrollHeight - body.scrollTop - body.clientHeight;
  const atBottom = fromBottom < 24;
  const firstKey = state.messages[0] ? JSON.stringify([state.messages[0].time, state.messages[0].text]) : null;
  const prepended = lastFirstKey !== null && firstKey !== lastFirstKey;
  const previousTop = body.scrollTop;
  const previousCount = thread.childElementCount;
  renderThread(thread, state, {
    onImage: (id, retry) => void room.ensureImage(id, retry),
    onPreview: url => void room.ensurePreview(url),
    onDate: itemId => void room.ensureDate(itemId),
    onShow: itemId => void room.showInKakao(itemId),
    onCaptureSettings: () => void room.openCaptureSettings(),
    onOpenLink: openLink,
  });
  if (atBottom) body.scrollTop = body.scrollHeight;
  else if (prepended) body.scrollTop = body.scrollHeight - body.clientHeight - fromBottom;
  else body.scrollTop = previousTop;
  $('new-messages').hidden = atBottom || thread.childElementCount <= previousCount;
  lastFirstKey = firstKey;
  const editing = document.activeElement === $('message');
  if (!editing || $('message').value !== state.draft) {
    if ($('message').value !== state.draft) { $('message').value = state.draft; resizeComposer(); }
  }
  $('message').disabled = !state.canSend;
  $('attach').disabled = !state.canSend;
  $('send').disabled = !state.canSend || state.sending?.status === 'sending' || (!state.draft.trim() && !state.attachments.length);
  renderTray($('tray'), state.attachments, id => room.removeAttachment(id));
  const notice = state.attachError ? attachErrors[state.attachError] : state.draftNotice ? '카카오톡에서 입력 내용이 바뀌어 다시 채웠어요.' : '';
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
  await model.connect();
  if (model.state.connection === 'connected') saveLive(localStorage, true);
});
$('refresh').addEventListener('click', () => { void model.refresh(); });
$('search').addEventListener('input', event => { query = event.target.value; listLimit = LIST_STEP; renderListView(model.state); });
$('list-body').addEventListener('scroll', () => {
  const body = $('list-body');
  if (body.scrollHeight - body.scrollTop - body.clientHeight > 400) return;
  listLimit += LIST_STEP;
  renderListView(model.state);
});
$('back').addEventListener('click', () => {
  showRoom(false);
  unavailableChat = null;
  lastFirstKey = null;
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
  if (body.scrollTop < 40) void room.loadOlder();
  if (body.scrollHeight - body.scrollTop - body.clientHeight < 24) $('new-messages').hidden = true;
});
$('new-messages').addEventListener('click', () => { $('thread-body').scrollTop = $('thread-body').scrollHeight; });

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

void prepareSidePanelOpener(chromeApi).then(open => {
  if (!open) return;
  $('open-sidepanel').hidden = false;
  $('open-sidepanel').addEventListener('click', () => void open());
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
room.subscribe(renderRoom);
let keptDraft = null;
room.subscribe(state => {
  if (state.status !== 'open' || model.state.source === 'mock' || state.draft === keptDraft) return;
  keptDraft = state.draft;
  void saveDraft(session, state.draft);
});
renderListView(model.state);
if (!isPreview && readLive(localStorage)) {
  void resume({
    session,
    connect: () => model.connect(),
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
    },
  });
}
