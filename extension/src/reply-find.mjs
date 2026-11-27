// Which message a reply answers. KakaoTalk only draws the quote, so the panel has the name and text read from that
// picture (spec 7.26) and looks for the nearest earlier message they match.

// Text recognition misses emoji and misreads punctuation and spacing, and KakaoTalk cuts a long quote with "…";
// only letters and digits are compared.
const letters = text => (text ?? '').normalize('NFC').replace(/[^\p{L}\p{N}]/gu, '').toLowerCase();

// A cut quote is the start of its message. Text recognition can still misread a letter or two, so a start within a
// small edit distance counts as well.
const COMPARED = 60;
function distance(a, b) {
  let previous = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i++) {
    const current = [i];
    for (let j = 1; j <= b.length; j++) current[j] = Math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
    previous = current;
  }
  return previous[b.length];
}

export function quoteMatches(quote, text) {
  const q = letters(quote).slice(0, COMPARED);
  const t = letters(text);
  if (!q || !t) return false;
  if (t.startsWith(q) || (q.length > t.length && q.startsWith(t) && t.length >= 4)) return true;
  if (q.length < 6) return false;
  return distance(q, t.slice(0, q.length)) <= Math.floor(q.length * 0.15);
}

const PHOTO_QUOTE = '사진';
const isPhoto = m => m.kind === 'photo' || Boolean(m.imageId) || (m.images?.length ?? 0) > 0;

// The index of the message the reply at `replyIndex` answers, or -1. `to` is the name KakaoTalk wrote ("나" for the
// reader); a message from that sender is preferred, since recognition can misread a name.
export function quotedIndex(messages, replyIndex, { to, quote } = {}) {
  if (!quote || replyIndex < 0) return -1;
  const fromSender = m => !to ? true : to === '나' ? m.mine : !m.mine && m.sender === to;
  const photoQuote = letters(quote) === PHOTO_QUOTE;
  const matches = m => m.kind !== 'date' && m.kind !== 'system'
    && (photoQuote ? isPhoto(m) || quoteMatches(quote, m.text) : quoteMatches(quote, m.text));
  for (const preferSender of [true, false]) {
    for (let i = replyIndex - 1; i >= 0; i--) {
      if (matches(messages[i]) && (!preferSender || fromSender(messages[i]))) return i;
    }
  }
  return -1;
}
