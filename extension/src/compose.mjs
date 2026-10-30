// Composer helpers shared by the room model and the room view.
export const PHOTO_TYPES = { 'image/jpeg': 'jpeg', 'image/png': 'png', 'image/heic': 'heic', 'image/heif': 'heic', 'image/gif': 'gif', 'image/webp': 'webp' };
export const MAX_ATTACHMENTS = 10;
export const MAX_PHOTO_BYTES = 20 * 1024 * 1024;

export function checkAttachment(file) {
  if (!Object.hasOwn(PHOTO_TYPES, file?.type)) return { ok: false, reason: 'type' };
  if (!(file.size <= MAX_PHOTO_BYTES)) return { ok: false, reason: 'size' };
  return { ok: true };
}

// Enter sends; Shift+Enter is a newline; an Enter that ends Hangul composition (isComposing, keyCode 229) never sends.
export function shouldSend(event) {
  return event.key === 'Enter' && !event.shiftKey && !event.isComposing && event.keyCode !== 229;
}

const LINK = /https?:\/\/[^\s<>"']+/g;
const TRAILING = /[.,!?;:)\]}'"…]+$/;

export function splitLinks(text) {
  const parts = [];
  let last = 0;
  for (const match of text.matchAll(LINK)) {
    const url = match[0].replace(TRAILING, '');
    if (match.index > last) parts.push({ text: text.slice(last, match.index) });
    parts.push({ url });
    last = match.index + url.length;
  }
  if (last < text.length) parts.push({ text: text.slice(last) });
  return parts;
}
