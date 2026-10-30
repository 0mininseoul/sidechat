import { NativeBridge } from './bridge.mjs';
import { SidechatModel } from './model.mjs';
import { mockConversation } from './mock-data.mjs';
import { prepareSidePanelOpener } from './panel-opener.mjs';

const $ = id => document.getElementById(id);
const bridge = new NativeBridge({
  connectNative: name => globalThis.chrome.runtime.connectNative(name),
  consumeLastError: () => { void globalThis.chrome?.runtime?.lastError; },
});
const model = new SidechatModel({ bridge });

const errors = {
  CONNECT_FAILED: '보조 프로그램에 연결할 수 없어요. 설치 상태를 확인한 뒤 다시 연결해 주세요.',
  DISCONNECTED: '보조 프로그램 연결이 필요해요. 연결이 종료되면 표시된 데이터도 지워져요.',
  TIMEOUT: '응답 시간이 초과되어 연결을 종료했어요. 다시 연결해 주세요.',
  INVALID_RESPONSE: '응답 형식을 확인할 수 없어 연결을 종료했어요.',
  AX_NOT_TRUSTED: '접근성 권한이 아직 허용되지 않았어요. macOS 설정에서 직접 확인해 주세요.',
  KAKAO_NOT_RUNNING: '실행 중인 카카오톡을 찾지 못했어요.',
  KAKAO_AMBIGUOUS: '공식 앱을 하나로 확인할 수 없어 읽기를 중단했어요.',
  WINDOW_UNAVAILABLE: '읽을 수 있는 공식 앱 창이 없어요.',
  LIST_UNAVAILABLE: '현재 창에서 보이는 채팅 목록을 찾지 못했어요.',
  STRUCTURE_UNEXPECTED: '현재 화면 구조를 확인할 수 없어 읽기를 중단했어요.',
  AX_TIMEOUT: '공식 앱 화면을 읽는 시간이 초과됐어요.',
  ORIGIN_DENIED: '이 확장의 연결이 허용되지 않았어요. 설치 정보를 확인해 주세요.',
  REQUEST_LIMIT: '요청 한도에 도달했어요. 연결을 종료한 뒤 다시 연결해 주세요.',
  RESPONSE_TOO_LARGE: '목록이 표시 가능한 크기를 초과했어요.',
};
const fallbackError = '보조 프로그램의 응답을 처리하지 못했어요. 연결 상태를 확인해 주세요.';

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function titleOf(chat) { return chat.title.trim() ? chat.title : '이름 정보 없음'; }
function previewOf(chat) { return chat.preview === null || !chat.preview.trim() ? '미리보기 정보 없음' : chat.preview; }
function timeOf(chat) { return chat.time === null || !chat.time.trim() ? '시각 정보 없음' : chat.time; }

function renderList(state) {
  const focusedId = document.activeElement?.dataset?.chatId;
  const fragment = document.createDocumentFragment();
  let restoreFocus;
  for (const chat of state.chats) {
    const row = element('button', 'chat-row');
    row.type = 'button';
    row.dataset.chatId = chat.id;
    row.setAttribute('aria-pressed', String(chat.id === state.selectedId));
    row.setAttribute('aria-label', `${titleOf(chat)}. ${previewOf(chat)}. 안 읽은 수 ${chat.unreadCount === null ? '확인 불가' : chat.unreadCount}.`);
    row.append(element('span', 'avatar', chat.isSelf ? '나' : titleOf(chat).slice(0, 1)));
    const content = element('span', 'chat-row-main');
    const top = element('span', 'row-top');
    const title = element('span', 'chat-title', titleOf(chat));
    if (chat.isSelf) title.append(element('span', 'self-label', '나'));
    top.append(title, element('span', 'chat-time', timeOf(chat)));
    const bottom = element('span', 'row-bottom');
    bottom.append(element('span', 'chat-preview', previewOf(chat)));
    if (chat.unreadCount === null) bottom.append(element('span', 'unread unknown', '확인 불가'));
    else if (chat.unreadCount > 0) bottom.append(element('span', 'unread', chat.unreadCount > 99 ? '99+' : String(chat.unreadCount)));
    content.append(top, bottom);
    row.append(content);
    row.addEventListener('click', () => model.select(chat.id));
    fragment.append(row);
    if (chat.id === focusedId) restoreFocus = row;
  }
  $('chat-list').replaceChildren(fragment);
  restoreFocus?.focus({ preventScroll: true });
  $('empty-list').hidden = state.chats.length > 0;
  $('empty-list').textContent = state.loading ? '목록을 가져오고 있어요.' : state.source === 'mock' ? '샘플 다시 보기를 눌러 가상 대화를 표시해 보세요.' : state.connection === 'connected' ? '보이는 목록을 가져오고 있어요.' : '연결하면 카카오톡에 보이는 목록을 실시간으로 보여줘요.';
  $('chat-count').textContent = String(state.chats.length);
}

function renderConversation(state) {
  const chat = state.chats.find(item => item.id === state.selectedId);
  const sample = state.source === 'mock';
  $('conversation-title').textContent = chat ? titleOf(chat) : sample ? '샘플 대화' : '목록 미리보기';
  $('detail-avatar').textContent = chat ? (chat.isSelf ? '나' : titleOf(chat).slice(0, 1)) : '·';
  $('source-badge').textContent = sample ? 'SAMPLE' : '실제 목록';
  $('source-badge').classList.toggle('actual', !sample);
  $('conversation-subtitle').textContent = sample ? '가상 대화 · 샘플 미리보기' : '목록에 이미 표시된 미리보기만';
  const fragment = document.createDocumentFragment();
  if (!chat) {
    fragment.append(element('p', 'empty-detail', sample ? '대화를 선택하면 가상 메시지가 여기에 보여요.' : '목록을 읽은 뒤 항목을 선택해 주세요.\n공식 앱의 방을 열지 않아요.'));
  } else if (sample) {
    fragment.append(element('p', 'day-divider', '직접 만든 샘플 · 오늘'));
    for (const message of mockConversation(chat.id)) {
      const row = element('div', `message${message.mine ? ' mine' : ''}`);
      if (!message.mine) row.append(element('span', 'message-avatar', '샘'));
      const body = element('div', 'message-body');
      if (!message.mine) body.append(element('p', 'message-sender', message.sender));
      body.append(element('p', 'bubble', message.text), element('span', 'message-time', message.time));
      row.append(body);
      fragment.append(row);
    }
  } else {
    const card = element('div', 'preview-card');
    card.append(element('h3', null, '목록에서 읽은 미리보기'), element('p', null, previewOf(chat)));
    const meta = element('div', 'preview-meta');
    meta.append(element('span', null, timeOf(chat)), element('span', null, `안 읽은 수: ${chat.unreadCount === null ? '확인 불가' : chat.unreadCount}`));
    card.append(meta);
    fragment.append(card, element('p', 'detail-note', '이 선택은 Sidechat 안에서만 이루어져요.\n방을 열거나 전체 대화 본문을 가져오지 않아요.'));
  }
  $('conversation-content').replaceChildren(fragment);
}

function render(state) {
  const sample = state.source === 'mock';
  const connected = state.connection === 'connected';
  $('mock-source').setAttribute('aria-pressed', String(sample));
  $('visible-source').setAttribute('aria-pressed', String(!sample));
  $('connection-dot').classList.toggle('connected', connected);
  $('connection-status').textContent = state.connection === 'connecting' ? '보조 프로그램에 연결 중' : connected ? '보조 프로그램 연결됨 · 메모리에서만 처리' : sample ? '로컬 샘플 · 호스트 미연결' : '실제 목록 · 호스트 미연결';
  $('connect').textContent = state.connection === 'connecting' ? '연결 중' : connected ? '연결 해제' : '연결';
  $('connect').disabled = state.connection === 'connecting';
  $('refresh').textContent = state.loading ? '가져오는 중' : sample ? '샘플 다시 보기' : '보이는 목록 읽기';
  $('refresh').disabled = state.loading || (!sample && !connected);
  const origin = sample ? state.listOrigin === 'host' ? '보조 프로그램에서 받은 가상 데이터예요.' : '직접 만든 가상 대화예요.' : '현재 화면에 보이는 목록을 연결된 동안 실시간으로 읽어요.';
  $('list-caption').textContent = state.observedAt ? `${origin} 호스트 관찰 ${new Date(state.observedAt).toLocaleTimeString('ko-KR', { hour: '2-digit', minute: '2-digit', second: '2-digit' })}` : origin;
  $('safe-error').hidden = !state.error;
  $('safe-error').textContent = state.error ? errors[state.error] || fallbackError : '';
  renderList(state);
  renderConversation(state);
}

$('mock-source').addEventListener('click', () => model.setSource('mock'));
$('visible-source').addEventListener('click', () => model.setSource('kakao-visible'));
$('connect').addEventListener('click', () => {
  if (model.state.connection === 'connected') model.disconnect();
  else void model.connect();
});
$('refresh').addEventListener('click', () => { void model.refresh(); });
$('composer').addEventListener('submit', event => event.preventDefault());
$('composer').addEventListener('keydown', event => { if (event.key === 'Enter') event.preventDefault(); });
void prepareSidePanelOpener(globalThis.chrome).then(open => {
  if (!open) return;
  $('open-sidepanel').hidden = false;
  $('open-sidepanel').addEventListener('click', () => {
    const result = open();
    void result.then(opened => {
      if (opened) return;
      $('safe-error').textContent = '사이드바를 열지 못했어요. 버튼을 다시 눌러 주세요.';
      $('safe-error').hidden = false;
    });
  });
});
// Pause real-time reads while the panel is not on screen.
document.addEventListener('visibilitychange', () => model.setActive(document.visibilityState === 'visible'));
window.addEventListener('pagehide', () => model.dispose(), { once: true });
model.subscribe(render);
render(model.state);
