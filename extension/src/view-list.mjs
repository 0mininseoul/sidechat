import { findRooms } from './chat-index.mjs';

// Chat list rows. Text is always set through textContent; nothing from a chat is parsed as HTML.
export function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

const titleOf = chat => chat.title.trim() ? chat.title : '이름 정보 없음';

// The list can hold thousands of rooms and is drawn again on every read, so only its first rows are built.
const drawn = new WeakMap();

export function renderList(container, chats, { query = '', limit = Infinity, onOpen }) {
  const found = findRooms(chats, query);
  const shown = found.slice(0, limit);
  const signature = JSON.stringify(shown);
  if (drawn.get(container) === signature) return found.length;
  drawn.set(container, signature);
  const focusedId = document.activeElement?.closest?.('.row')?.dataset.chatId;
  container.replaceChildren(...shown.map(chat => {
    const row = element('button', `row${chat.unreadCount ? ' unread' : ''}`);
    row.type = 'button';
    row.dataset.chatId = chat.id;
    const unread = chat.unreadCount === null ? '안 읽은 수 확인 불가' : chat.unreadCount ? `안 읽은 메시지 ${chat.unreadCount}개` : '';
    row.setAttribute('aria-label', [titleOf(chat), chat.preview ?? '', chat.time ?? '', unread].filter(Boolean).join(', '));
    const top = element('span', 'row-top');
    top.append(element('span', 'name', titleOf(chat)));
    if (chat.isSelf) top.append(element('span', 'self-tag', '나'));
    top.append(element('span', 'time', chat.time ?? ''));
    const bottom = element('span', 'row-bottom');
    bottom.append(element('span', 'preview', chat.preview ?? '미리보기 정보 없음'));
    if (chat.unreadCount === null) { const dot = element('span', 'badge-unknown'); dot.title = '안 읽은 수 확인 불가'; bottom.append(dot); }
    else if (chat.unreadCount > 0) bottom.append(element('span', 'badge', chat.unreadCount > 999 ? '999+' : String(chat.unreadCount)));
    row.append(top, bottom);
    row.addEventListener('click', () => onOpen(chat));
    return row;
  }));
  if (focusedId) container.querySelector(`[data-chat-id="${CSS.escape(focusedId)}"]`)?.focus({ preventScroll: true });
  return found.length;
}
