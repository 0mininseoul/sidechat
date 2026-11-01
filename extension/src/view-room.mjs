import { element } from './view-list.mjs';
import { splitLinks } from './compose.mjs';
import { messageParts } from './message-parts.mjs';

// Room thread rendering. Images arrive as data: URLs from the model; links open through onOpenLink.
const ICON_X = '<svg viewBox="0 0 10 10"><path d="m2.5 2.5 5 5m0-5-5 5"/></svg>';

export function linkedText(className, text, onOpenLink) {
  const node = element('div', className);
  for (const part of splitLinks(text ?? '')) {
    if (part.text !== undefined) { node.append(document.createTextNode(part.text)); continue; }
    const link = element('a', null, part.url);
    link.href = part.url;
    link.addEventListener('click', event => { event.preventDefault(); onOpenLink(part.url); });
    node.append(link);
  }
  return node;
}

function meta(message, showTime) {
  const box = element('span', 'meta');
  if (message.unreadCount > 0) box.append(element('span', 'count', String(message.unreadCount)));
  if (showTime && message.time) box.append(element('span', 't', message.time));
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
  if (message.images.some(image => room.images[image.imageId]?.code === 'CAPTURE_DENIED')) {
    return captureDenied(room, handlers, () => message.images.forEach(image => handlers.onImage(image.imageId, true)));
  }
  const width = Math.min(240, message.width);
  const scale = width / message.width;
  const box = element('button', 'bundle');
  box.type = 'button';
  box.style.width = `${width}px`;
  box.style.height = `${Math.round(message.height * scale)}px`;
  if (message.itemId) { box.title = '카카오톡에서 보기'; box.addEventListener('click', () => handlers.onShow(message.itemId)); }
  for (const image of message.images) {
    const entry = room.images[image.imageId];
    if (!entry) handlers.onImage(image.imageId);
    const cell = element(entry?.status === 'ready' ? 'img' : 'span', 'bundle-cell');
    Object.assign(cell.style, { left: `${image.x * scale}px`, top: `${image.y * scale}px`, width: `${image.width * scale}px`, height: `${image.height * scale}px` });
    if (entry?.status === 'ready') { cell.alt = '사진'; cell.src = entry.url; }
    box.append(cell);
  }
  return box;
}

export function photo(message, room, handlers, label) {
  if (message.images?.length > 1) return bundle(message, room, handlers);
  const entry = message.imageId && room.images[message.imageId];
  if (message.imageId && !entry) handlers.onImage(message.imageId);
  const holder = element('div');
  if (entry?.status === 'ready') {
    const button = element('button', 'photo');
    button.type = 'button';
    button.title = message.itemId ? '카카오톡에서 보기' : '';
    const img = element('img');
    img.alt = label;
    img.src = entry.url;
    button.append(img);
    if (message.itemId) button.addEventListener('click', () => handlers.onShow(message.itemId));
    else button.disabled = true;
    holder.append(button);
  } else if (entry?.code === 'CAPTURE_DENIED') {
    holder.append(captureDenied(room, handlers, () => handlers.onImage(message.imageId, true)));
  } else if (entry?.status === 'error') {
    const failed = element('div', 'photo placeholder');
    const retry = element('button', null, '다시 시도');
    retry.type = 'button';
    retry.className = 'chip';
    retry.addEventListener('click', () => handlers.onImage(message.imageId, true));
    failed.append(element('span', null, '사진을 불러오지 못했어요'), retry);
    holder.append(failed);
  } else {
    holder.append(element('div', 'photo placeholder', '불러오는 중'));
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

function textPart(part, message, room, handlers) {
  const holder = element('div');
  holder.append(linkedText(message.mine ? 'bubble' : 'text', part.text, handlers.onOpenLink));
  if (part.url) holder.append(linkCard(part.url, room, handlers));
  return holder;
}

function content(message, room, handlers) {
  const holder = element('div', 'parts');
  for (const part of messageParts(message)) {
    if (part.type === 'text') holder.append(textPart(part, message, room, handlers));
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
  return holder;
}

export const SENDING_TEXT = { sending: '보내는 중', unconfirmed: '전송을 확인하지 못했어요', failed: '보내지 못했어요' };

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
  room.messages.forEach((message, index) => {
    if (index === room.firstUnreadIndex) { out.push(element('div', 'unread-line', '여기서부터 안 읽은 메시지')); group = null; }
    if (message.kind === 'date') {
      const entry = message.itemId ? room.dates?.[message.itemId] : null;
      if (message.itemId && !entry) handlers.onDate?.(message.itemId);
      const label = message.text ?? (entry?.status === 'ready' ? entry.text : '');
      out.push(label ? element('div', 'day', label) : element('div', 'day-line'));
      group = null;
      return;
    }
    if (message.kind === 'system') { out.push(element('div', 'system', message.text ?? '')); group = null; return; }
    if (message.mine) {
      const row = element('div', 'mine');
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
    item.append(content(message, room, handlers), meta(message, true));
    group.node.append(item);
  });
  const sending = room.sending;
  if (sending && SENDING_TEXT[sending.status]) {
    const row = element('div', 'mine');
    const state = element('span', `state${sending.status === 'sending' ? '' : ' warn'}`, SENDING_TEXT[sending.status]);
    const parts = [sending.photoCount ? `사진 ${sending.photoCount}장` : '', sending.text].filter(Boolean).join(' · ');
    row.append(state, element('div', 'bubble pending', parts));
    out.push(row);
  }
  container.replaceChildren(...out);
}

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
