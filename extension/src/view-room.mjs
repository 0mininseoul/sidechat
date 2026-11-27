import { element } from './view-list.mjs';
import { splitLinks } from './compose.mjs';
import { messageParts } from './message-parts.mjs';

// Room thread rendering. Images arrive as data: URLs from the model; links open through onOpenLink.
const ICON_X = '<svg viewBox="0 0 10 10"><path d="m2.5 2.5 5 5m0-5-5 5"/></svg>';

// A long address shows its site and the start of its path; the whole address opens on click.
export function shortUrl(url) {
  const bare = url.replace(/^https?:\/\//i, '').replace(/^www\./i, '');
  return bare.length > 32 ? `${bare.slice(0, 30)}…` : bare;
}

// KakaoTalk shows the start of a long text and ends it with an ellipsis; the host marks those with an item to show.
export const looksCut = message => message.kind === 'text' && Boolean(message.itemId) && /(\.\.\.|…)\s*$/.test(message.text ?? '');

// Photos and date labels are cut from captures of KakaoTalk one at a time, so each is asked for once it comes into view.
export function whenSeen(handlers, node, keys, load) {
  if (handlers.whenSeen) handlers.whenSeen(node, keys, load);
  else load();
}

export function linkedText(className, text, onOpenLink) {
  const node = element('div', className);
  for (const part of splitLinks(text ?? '')) {
    if (part.text !== undefined) { node.append(document.createTextNode(part.text)); continue; }
    const link = element('a', null, shortUrl(part.url));
    link.href = part.url;
    link.title = part.url;
    link.addEventListener('click', event => { event.preventDefault(); onOpenLink(part.url); });
    node.append(link);
  }
  return node;
}

// A text box that wraps keeps the whole width it may take, so a bubble whose last word moved down ends in a gap.
// Each wrapped bubble is narrowed to its longest line, as a native text view sizes it. All widths are read before
// any is set, so the panel lays out twice however many bubbles there are.
export function fitBubbles(container) {
  const bubbles = [...container.querySelectorAll('.bubble')];
  for (const bubble of bubbles) bubble.style.width = '';
  const widths = bubbles.map(bubble => {
    const range = document.createRange();
    range.selectNodeContents(bubble);
    const lines = [...range.getClientRects()].filter(line => line.width > 0);
    if (new Set(lines.map(line => Math.round(line.top))).size < 2) return null;
    const style = getComputedStyle(bubble);
    const edges = ['paddingLeft', 'paddingRight', 'borderLeftWidth', 'borderRightWidth'].reduce((sum, key) => sum + parseFloat(style[key]), 0);
    const start = bubble.getBoundingClientRect().left + parseFloat(style.paddingLeft) + parseFloat(style.borderLeftWidth);
    return Math.ceil(Math.max(...lines.map(line => line.right)) - start + edges);
  });
  bubbles.forEach((bubble, index) => { if (widths[index]) bubble.style.width = `${widths[index]}px`; });
}

function meta(message, showTime, className = 'meta') {
  const box = element('span', className);
  if (message.unreadCount > 0) box.append(element('span', 'count', String(message.unreadCount)));
  if (showTime && message.time) box.append(element('span', 't', message.time));
  return box;
}

// What each failure means for a photo. Codes come from the host; nothing from a conversation is shown.
const PHOTO_ERRORS = {
  AX_TIMEOUT: '카카오톡 응답이 늦어 사진을 불러오지 못했어요.',
  CAPTURE_TIMEOUT: '카카오톡 응답이 늦어 사진을 불러오지 못했어요.',
  CAPTURE_NO_WINDOW: '카카오톡 방 창을 찾지 못해 사진을 불러오지 못했어요.',
  CAPTURE_OFF_SCREEN: '카카오톡 방 창에 사진이 다 보이지 않아 불러오지 못했어요.',
  CAPTURE_MINIMIZED: '카카오톡 방 창이 최소화돼 있어 사진을 불러오지 못했어요.',
  CAPTURE_HIDDEN: '카카오톡 방 창이 지금 화면에 없어 사진을 불러오지 못했어요.',
  IMAGE_UNAVAILABLE: '이 사진은 카카오톡에서 볼 수 있어요.',
  ROOM_UNAVAILABLE: '방 창이 닫혀 사진을 불러오지 못했어요.',
};
export const photoErrorText = code => PHOTO_ERRORS[code] ?? '사진을 불러오지 못했어요.';

function photoFailed(message, imageIds, code, handlers) {
  const box = element('div', 'photo placeholder');
  if (message.width && message.height) box.style.aspectRatio = `${message.width} / ${message.height}`;
  const retry = element('button', 'chip', '다시 시도');
  retry.type = 'button';
  retry.addEventListener('click', () => imageIds.forEach(id => handlers.onImage(id, true)));
  box.append(element('span', null, photoErrorText(code)), retry);
  // Coming back into view is a chance for the one try a passing failure gets on its own.
  whenSeen(handlers, box, imageIds.map(id => `image:${id}`), () => imageIds.forEach(id => handlers.onImage(id)));
  if (message.itemId) {
    const show = element('button', 'chip', '카카오톡에서 보기');
    show.type = 'button';
    show.addEventListener('click', () => handlers.onShow(message.itemId));
    box.append(show);
  }
  return box;
}

// Photos come from a capture of the KakaoTalk window, which macOS allows only with Screen Recording on.
function captureDenied(room, handlers, retry) {
  const box = element('div', 'photo placeholder denied');
  const action = element('button', 'chip', room.captureHelp ? '다시 시도' : '권한 설정 열기');
  action.type = 'button';
  action.addEventListener('click', room.captureHelp ? retry : () => handlers.onCaptureSettings());
  box.append(element('span', null, room.captureHelp
    ? '시스템 설정 › 화면 기록에서 ‘Sidechat 보조 앱’을 켠 뒤, 연결을 끊었다가 다시 연결해 주세요.'
    : '사진을 보려면 Sidechat 보조 앱에 화면 기록 권한이 필요해요.'), action);
  return box;
}

// A bundle keeps KakaoTalk's arrangement: each image is placed at its offset inside the bundle box.
function bundle(message, room, handlers) {
  const ids = message.images.map(image => image.imageId);
  if (ids.some(id => room.images[id]?.code === 'CAPTURE_DENIED')) {
    return captureDenied(room, handlers, () => ids.forEach(id => handlers.onImage(id, true)));
  }
  const failed = ids.map(id => room.images[id]).find(entry => entry?.status === 'error');
  if (failed && ids.every(id => room.images[id]?.status !== 'ready')) return photoFailed(message, ids.filter(id => room.images[id]?.status === 'error'), failed.code, handlers);
  // Sized like KakaoTalk up to 240px, and narrower when the panel leaves less room beside the time.
  const box = element('button', 'bundle');
  box.type = 'button';
  box.style.width = `${Math.min(240, message.width)}px`;
  box.style.aspectRatio = `${message.width} / ${message.height}`;
  const share = (value, whole) => `${(value / whole) * 100}%`;
  if (message.itemId) { box.title = '카카오톡에서 보기'; box.addEventListener('click', () => handlers.onShow(message.itemId)); }
  const missing = ids.filter(id => !room.images[id]);
  if (missing.length) whenSeen(handlers, box, missing.map(id => `image:${id}`), () => missing.forEach(id => handlers.onImage(id)));
  for (const image of message.images) {
    const entry = room.images[image.imageId];
    const cell = element(entry?.status === 'ready' ? 'img' : 'span', 'bundle-cell');
    Object.assign(cell.style, { left: share(image.x, message.width), top: share(image.y, message.height), width: share(image.width, message.width), height: share(image.height, message.height) });
    if (entry?.status === 'ready') { cell.alt = '사진'; cell.src = entry.url; }
    box.append(cell);
  }
  return box;
}

// KakaoTalk's own width for a photo, up to 240px. Left to the layout, a photo took whatever room was beside its time:
// photos of one size came out in different sizes, and one without a time stopped short of the right edge.
export const kakaoWidth = message => (message.width > 0 ? `${Math.min(240, message.width)}px` : '');

export function photo(message, room, handlers, label) {
  if (message.images?.length > 1) return bundle(message, room, handlers);
  const entry = message.imageId && room.images[message.imageId];
  const holder = element('div');
  if (entry?.status === 'ready') {
    const button = element('button', 'photo');
    button.type = 'button';
    button.style.width = kakaoWidth(message);
    button.title = message.itemId ? '카카오톡에서 보기' : '';
    const img = element('img');
    img.alt = label;
    // The size is known before the picture decodes, so the thread does not grow under the reader.
    if (entry.width && entry.height) { img.width = entry.width; img.height = entry.height; }
    img.src = entry.url;
    button.append(img);
    if (message.itemId) button.addEventListener('click', () => handlers.onShow(message.itemId));
    else button.disabled = true;
    holder.append(button);
  } else if (entry?.code === 'CAPTURE_DENIED') {
    holder.append(captureDenied(room, handlers, () => handlers.onImage(message.imageId, true)));
  } else if (entry?.status === 'error') {
    holder.append(photoFailed(message, [message.imageId], entry.code, handlers));
  } else {
    const waiting = element('div', 'photo placeholder', '불러오는 중');
    waiting.style.width = kakaoWidth(message);
    // KakaoTalk's own size for the photo, so the place it takes does not change when it arrives.
    if (message.width && message.height) waiting.style.aspectRatio = `${message.width} / ${message.height}`;
    if (message.imageId && !entry) whenSeen(handlers, waiting, [`image:${message.imageId}`], () => handlers.onImage(message.imageId));
    holder.append(waiting);
  }
  if (label !== '사진') holder.append(element('div', 'photo-label', label));
  return holder;
}

function linkCard(url, room, handlers) {
  const entry = room.previews[url];
  if (!entry) handlers.onPreview(url);
  if (!entry || entry.status === 'loading') return element('div', 'card loading');
  if (entry.status === 'fallback') {
    const line = element('a', 'link-line', url);
    line.href = url;
    line.addEventListener('click', event => { event.preventDefault(); handlers.onOpenLink(url); });
    return line;
  }
  const card = element('button', 'card');
  card.type = 'button';
  if (entry.image) { const img = element('img'); img.alt = ''; img.src = entry.image; card.append(img); }
  const body = element('div', 'card-body');
  if (entry.title) body.append(element('div', 'card-title', entry.title));
  if (entry.description) body.append(element('div', 'card-desc', entry.description));
  let host = '';
  try { host = new URL(url).hostname; } catch { /* shown as is */ }
  body.append(element('div', 'card-site', entry.siteName || host));
  card.append(body);
  card.addEventListener('click', () => handlers.onOpenLink(url));
  return card;
}

function cutButton(message, handlers) {
  const show = element('button', 'cut', '카카오톡에서 전체 보기');
  show.type = 'button';
  show.addEventListener('click', () => handlers.onShow(message.itemId));
  return show;
}

function textPart(part, message, room, handlers, tail) {
  const holder = element('div');
  const text = linkedText(message.mine ? 'bubble' : 'text', part.text, handlers.onOpenLink);
  if (tail) text.append(tail);
  holder.append(text);
  if (part.url) holder.append(linkCard(part.url, room, handlers));
  if (looksCut(message) && !message.buttons) holder.append(cutButton(message, handlers));
  return holder;
}

// `tail` is the time of someone else's message; it goes at the end of a last text that has no card under it.
// Whom a reply answers and what, as KakaoTalk shows it above the reply (spec 7.26). Read once the reply is in view.
export function replyLabel(message, room) {
  const entry = room.replies?.[message.replyId];
  if (entry?.status !== 'ready') return { to: '답장', quote: entry?.status === 'fallback' && entry.tries >= 2 ? '카카오톡에서 볼 수 있어요' : '' };
  return { to: entry.to ? `${entry.to}에게 답장` : '답장', quote: entry.quote ?? '' };
}

export function jumpOnTap(node, jump) {
  node.classList.add('jumps');
  node.setAttribute('role', 'button');
  node.tabIndex = 0;
  node.title = '원글로 이동';
  node.addEventListener('click', jump);
  node.addEventListener('keydown', event => { if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); jump(); } });
}

function replyBlock(message, room, handlers) {
  const { to, quote } = replyLabel(message, room);
  const block = element('div', 'reply');
  block.append(element('div', 'reply-to', to));
  const entry = room.replies?.[message.replyId];
  if (entry?.status === 'fallback' && entry.tries >= 2) {
    // What it answers could not be read; KakaoTalk shows it at the reply.
    const open = element('button', 'reply-open', '카카오톡에서 보기');
    open.type = 'button';
    open.addEventListener('click', () => handlers.onShow(message.replyId));
    block.append(open);
  } else if (quote) block.append(element('div', 'reply-quote', quote));
  // Like KakaoTalk, a tap on a quote that was read goes to the message it answers.
  if (entry?.status === 'ready' && quote && handlers.onJump) jumpOnTap(block, () => handlers.onJump(message.replyId));
  if (!room.replies?.[message.replyId] && handlers.onReply) whenSeen(handlers, block, [`reply:${message.replyId}`], () => handlers.onReply(message.replyId));
  return block;
}

function content(message, room, handlers, tail = null) {
  const holder = element('div', 'parts');
  if (message.replyId) holder.append(replyBlock(message, room, handlers));
  const parts = messageParts(message);
  const last = parts.at(-1);
  holder.placedTail = Boolean(tail && last?.type === 'text' && !last.url);
  // A channel card's buttons have no readable labels, so they open the card in KakaoTalk (spec 7.27).
  if (message.buttons && message.itemId) holder.placedTail = false;
  for (const part of parts) {
    if (part.type === 'text') holder.append(textPart(part, message, room, handlers, holder.placedTail && part === last ? tail : null));
    else if (part.type === 'photo') holder.append(photo(message, room, handlers, '사진'));
    else if (part.type === 'video') holder.append(photo(message, room, handlers, '동영상 · 재생은 카카오톡에서'));
    else if (part.type === 'emoticon') {
      const show = element('button', 'emoticon-btn', '이모티콘 보기');
      show.type = 'button';
      if (part.itemId) show.addEventListener('click', () => handlers.onShow(part.itemId));
      else { show.disabled = true; show.title = '카카오톡에서 확인해 주세요'; }
      holder.append(show);
    } else if (part.type === 'file') holder.append(element('div', 'chip-box', `파일 · ${part.name}`));
    else holder.append(element('div', 'chip-box', '카카오톡에서 확인할 수 있는 메시지'));
  }
  if (message.buttons && message.itemId) {
    const open = element('button', 'cut', '카카오톡에서 열기');
    open.type = 'button';
    open.addEventListener('click', () => handlers.onShow(message.itemId));
    holder.append(open);
  }
  return holder;
}

// A channel's card (알림톡 and the like) is drawn as one card: a head, its picture, its lines, and the button that opens
// it in KakaoTalk, so it reads apart from a chat (2026-11-27 user request). The host sends the picture as a photo just
// before the card's text, from the same channel at the same time.
export const CARD_HEAD = '알림톡 도착';
export function cardPhotoIndices(messages) {
  const folded = new Set();
  messages.forEach((message, index) => {
    const before = messages[index - 1];
    if (message.buttons && !message.mine && before?.kind === 'photo' && !before.mine && before.sender === message.sender && before.time === message.time) folded.add(index - 1);
  });
  return folded;
}

export function cardLines(text) {
  const lines = (text ?? '').split('\n');
  const head = lines[0]?.trim() === CARD_HEAD ? lines.shift().trim() : null;
  // A label and its value come as one line split by two spaces (spec 7.29).
  return { head, rows: lines.filter(line => line.trim()).map(line => {
    const at = line.indexOf('  ');
    return at > 0 && at <= 12 ? { label: line.slice(0, at), value: line.slice(at).trim() } : { text: line };
  }) };
}

function channelCard(message, picture, room, handlers) {
  const card = element('div', 'channel-card');
  const { head, rows } = cardLines(message.text);
  card.append(element('div', 'channel-head', head ?? '채널 메시지'));
  if (picture) {
    const shown = photo(picture, room, handlers, '사진');
    shown.classList.add('channel-photo');
    card.append(shown);
  }
  const body = element('div', 'channel-body');
  for (const row of rows) {
    if (row.label) {
      const line = element('div', 'channel-field');
      line.append(element('span', 'channel-label', row.label), linkedText('channel-value', row.value, handlers.onOpenLink));
      body.append(line);
    } else body.append(linkedText('channel-line', row.text, handlers.onOpenLink));
  }
  card.append(body);
  if (message.itemId) {
    const open = element('button', 'channel-open', '카카오톡에서 열기');
    open.type = 'button';
    open.addEventListener('click', () => handlers.onShow(message.itemId));
    card.append(open);
  }
  return card;
}

// Only a send that went wrong is marked; one on its way looks sent (2026-11-18 user request).
export const SENDING_TEXT = { unconfirmed: '전송을 확인하지 못했어요', failed: '보내지 못했어요' };

// KakaoTalk marks where the reader stopped; the host sends it as a system line with this text (spec 7.24).
export const isReadMarker = message => message.kind === 'system' && message.text === '여기까지 읽었습니다';

export function renderThread(container, room, handlers) {
  const out = [];
  if (room.loading && !room.messages.length) {
    const box = element('div', 'loading');
    box.setAttribute('role', 'status');
    box.append(element('span', 'spinner'), element('span', null, '대화를 불러오고 있어요'));
    container.replaceChildren(box);
    return;
  }
  let group = null;
  // KakaoTalk's own marker stands in for the panel's, so the thread never shows two.
  const marked = room.messages.some(isReadMarker);
  const cardPhotos = cardPhotoIndices(room.messages);
  room.messages.forEach((message, index) => {
    if (cardPhotos.has(index)) return;
    if (index === room.firstUnreadIndex && !marked) { out.push(element('div', 'unread-line', '여기서부터 안 읽은 메시지')); group = null; }
    if (isReadMarker(message)) { out.push(element('div', 'unread-line', message.text)); group = null; return; }
    if (message.kind === 'date') {
      const entry = message.itemId ? room.dates?.[message.itemId] : null;
      const label = message.text ?? (entry?.status === 'ready' ? entry.text : '');
      const node = label ? element('div', 'day', label) : element('div', 'day-line');
      if (message.itemId && !entry && handlers.onDate) whenSeen(handlers, node, [`date:${message.itemId}`], () => handlers.onDate(message.itemId));
      out.push(node);
      group = null;
      return;
    }
    if (message.kind === 'system') { out.push(element('div', 'system', message.text ?? '')); group = null; return; }
    if (message.mine) {
      const row = element('div', 'mine');
      row.dataset.at = String(index);
      row.append(meta(message, true), content(message, room, handlers));
      out.push(row);
      group = null;
      return;
    }
    if (!group || group.sender !== message.sender) {
      const node = element('div', 'group');
      node.append(element('div', 'who', message.sender ?? ''));
      out.push(node);
      group = { sender: message.sender, node };
    }
    // Like KakaoTalk, the time sits beside each message that shows one there (the last of a minute).
    const item = element('div', 'item');
    item.dataset.at = String(index);
    if (message.buttons) {
      item.append(channelCard(message, cardPhotos.has(index - 1) ? room.messages[index - 1] : null, room, handlers), meta(message, true));
      group.node.append(item);
      return;
    }
    const tail = message.time || message.unreadCount > 0 ? meta(message, true, 'meta-inline') : null;
    const body = content(message, room, handlers, tail);
    item.append(body);
    if (!body.placedTail) item.append(meta(message, true));
    group.node.append(item);
  });
  // Messages on their way sit at the bottom from the moment they are sent, in order, until the room shows them,
  // looking like any message sent; only one that went wrong is marked.
  for (const item of room.outbox) {
    const row = element('div', 'mine');
    const label = SENDING_TEXT[item.status];
    row.append(label ? element('span', 'state warn', label) : meta({ time: item.time, unreadCount: 0 }, true));
    row.append(element('div', 'bubble', outboxText(item)));
    out.push(row);
  }
  container.replaceChildren(...out);
}

export const outboxText = item => [item.photoCount ? `사진 ${item.photoCount}장` : '', item.text].filter(Boolean).join(' · ');

export function renderTray(tray, attachments, onRemove) {
  tray.hidden = attachments.length === 0;
  for (const img of tray.querySelectorAll('img')) URL.revokeObjectURL(img.src);
  tray.replaceChildren(...attachments.map(attachment => {
    const item = element('div', 'tray-item');
    const img = element('img');
    img.alt = attachment.name;
    try { img.src = URL.createObjectURL(attachment.file); } catch { /* preview only */ }
    const remove = element('button');
    remove.type = 'button';
    remove.setAttribute('aria-label', `${attachment.name} 빼기`);
    remove.innerHTML = ICON_X;
    remove.addEventListener('click', () => onRemove(attachment.id));
    item.append(img, remove);
    return item;
  }));
}
