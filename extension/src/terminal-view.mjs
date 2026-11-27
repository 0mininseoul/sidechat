import { element } from './view-list.mjs';
import { messageParts } from './message-parts.mjs';
import { SENDING_TEXT, isReadMarker, jumpOnTap, linkedText, looksCut, photo, replyLabel, whenSeen, outboxText } from './view-room.mjs';

// The room as plain lines, for a screen someone else might glance at. No photo is drawn or even read until its [사진]
// is pressed. Date dividers are still read once in view, since they show only a date.
const NO_TIME = '--:--';

export function clock(time) {
  // A Mac set to 24-hour time shows KakaoTalk's times that way already.
  const plain = /^(\d{1,2}):(\d{2})$/.exec(time?.trim() ?? '');
  if (plain && Number(plain[1]) < 24) return `${plain[1].padStart(2, '0')}:${plain[2]}`;
  const found = /^(오전|오후) (\d{1,2}):(\d{2})$/.exec(time?.trim() ?? '');
  if (!found) return NO_TIME;
  const hour = Number(found[2]) % 12 + (found[1] === '오후' ? 12 : 0);
  return `${String(hour).padStart(2, '0')}:${found[3]}`;
}

// KakaoTalk shows the time only on the last message of a minute, so the ones before it take that time.
export function terminalLines(messages) {
  const times = [];
  let next = null;
  for (let index = messages.length - 1; index >= 0; index--) {
    const { kind, mine, sender, time } = messages[index];
    if (kind === 'date' || kind === 'system') next = null;
    else if (time) next = { mine, sender, time };
    else if (next && (next.mine !== mine || next.sender !== sender)) next = null;
    times[index] = next?.time ?? null;
  }
  return messages.map((message, index) => ({ message, clock: clock(times[index]), who: message.mine ? '나' : message.sender ?? '' }));
}

function prefix(line) {
  return `[${line.clock}] ${line.who ? `${line.who}: ` : ''}`;
}

function toggle(label, key, opened, onChange) {
  const button = element('button', 'term-tag', label);
  button.type = 'button';
  button.addEventListener('click', () => {
    if (!opened.delete(key)) opened.add(key);
    onChange();
  });
  return button;
}

function label(text) { return element('span', 'term-label', text); }

function unread(message) { return message.unreadCount > 0 ? [element('span', 'term-dim', ` (${message.unreadCount})`)] : []; }

function picture(line, room, handlers, opened, name, caption) {
  const { message } = line;
  const keys = message.images?.length ? message.images.map(image => image.imageId) : [message.imageId];
  const key = keys[0];
  const text = keys.length > 1 ? `[${name} ${keys.length}장]` : `[${name}]`;
  const row = element('div', 'term-line');
  row.append(document.createTextNode(prefix(line)), key ? toggle(text, key, opened, handlers.onChange) : label(text), ...unread(message));
  if (!opened.has(key)) return [row];
  return [row, photo(message, room, handlers, caption)];
}

function lineFor(line, room, handlers, opened) {
  const out = [];
  if (line.message.replyId) {
    const { to, quote } = replyLabel(line.message, room);
    const row = element('div', 'term-reply', `  ↳ ${to}${quote ? `: ${quote}` : ''}`);
    if (room.replies?.[line.message.replyId]?.status === 'ready' && quote && handlers.onJump) jumpOnTap(row, () => handlers.onJump(line.message.replyId));
    if (!room.replies?.[line.message.replyId] && handlers.onReply) whenSeen(handlers, row, [`reply:${line.message.replyId}`], () => handlers.onReply(line.message.replyId));
    out.push(row);
  }
  for (const part of messageParts(line.message)) {
    if (part.type === 'photo') out.push(...picture(line, room, handlers, opened, '사진', '사진'));
    else if (part.type === 'video') out.push(...picture(line, room, handlers, opened, '동영상', '동영상 · 재생은 카카오톡에서'));
    else {
      const row = element('div', 'term-line');
      row.append(document.createTextNode(prefix(line)));
      if (part.type === 'text') {
        row.append(linkedText('term-text', part.text, handlers.onOpenLink));
        if (line.message.buttons && line.message.itemId) {
          const open = element('button', 'term-tag', ' [카카오톡에서 열기]');
          open.type = 'button';
          open.addEventListener('click', () => handlers.onShow(line.message.itemId));
          row.append(open);
        } else if (looksCut(line.message)) {
          const show = element('button', 'term-tag', ' [전체 보기]');
          show.type = 'button';
          show.addEventListener('click', () => handlers.onShow(line.message.itemId));
          row.append(show);
        }
      }
      else if (part.type === 'emoticon') {
        const show = element('button', 'term-tag', '[이모티콘]');
        show.type = 'button';
        if (part.itemId) show.addEventListener('click', () => handlers.onShow(part.itemId));
        else show.disabled = true;
        row.append(show);
      } else if (part.type === 'file') row.append(label(`[파일] ${part.name}`));
      else row.append(label('[카카오톡에서 확인]'));
      row.append(...unread(line.message));
      out.push(row);
    }
  }
  return out;
}

export function renderTerminal(container, room, handlers, opened) {
  if (room.loading && !room.messages.length) {
    container.replaceChildren(element('div', 'term-dim', '대화를 불러오고 있어요'));
    return;
  }
  const out = [];
  const marked = room.messages.some(isReadMarker);
  terminalLines(room.messages).forEach((line, index) => {
    const { message } = line;
    if (index === room.firstUnreadIndex && !marked) out.push(element('div', 'term-rule', '여기서부터 안 읽은 메시지'));
    if (isReadMarker(message)) { out.push(element('div', 'term-rule', message.text)); return; }
    if (message.kind === 'date') {
      const entry = message.itemId ? room.dates?.[message.itemId] : null;
      // Until its label is read, a date shows as a bare rule, which is also what asks for the label once in view.
      const rule = element('div', 'term-rule', message.text ?? (entry?.status === 'ready' ? entry.text : ''));
      if (message.itemId && !entry && handlers.onDate) whenSeen(handlers, rule, [`date:${message.itemId}`], () => handlers.onDate(message.itemId));
      out.push(rule);
      return;
    }
    if (message.kind === 'system') { out.push(element('div', 'term-dim', message.text ?? '')); return; }
    const nodes = lineFor(line, room, handlers, opened);
    if (nodes[0]) nodes[0].dataset.at = String(index);
    out.push(...nodes);
  });
  for (const item of room.outbox) {
    const label = SENDING_TEXT[item.status];
    out.push(element('div', `term-line${label ? ' term-warn' : ''}`, `[${clock(item.time)}] 나: ${outboxText(item)}${label ? ` (${label})` : ''}`));
  }
  container.replaceChildren(...out);
}
