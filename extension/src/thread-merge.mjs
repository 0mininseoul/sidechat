// Merge a fresh read of the visible KakaoTalk window into the thread Sidechat already shows.
// Messages carry no stable IDs, so overlap is found by content. Volatile fields (unread counts,
// image IDs, sizes) are excluded from the match and refreshed from the newer read.

export function messageKey(m) {
  return JSON.stringify([m.kind, m.mine, m.sender, m.time, m.text]);
}

// KakaoTalk shows a time only on the last message of each minute, so a message loses its time when a newer one
// arrives in the same minute. Two messages are the same when all else agrees and their times agree or one has none.
const matchKey = m => ({ body: JSON.stringify([m.kind, m.mine, m.sender, m.text]), time: m.time ?? null });
const same = (a, b) => a.body === b.body && (a.time === b.time || a.time === null || b.time === null);

function matches(previousKeys, from, incomingKeys, start, length) {
  for (let j = 0; j < length; j++) if (!same(previousKeys[from + j], incomingKeys[start + j])) return false;
  return true;
}

// 'bottom': incoming is the bottom of the room; overlap is a suffix of previous, earliest alignment wins.
// 'older': incoming sits above; overlap is a prefix of previous, latest alignment wins.
export function mergeThread(previous, incoming, mode) {
  if (!previous.length) return { messages: [...incoming], appended: mode === 'bottom' ? incoming.length : 0, prepended: mode === 'older' ? incoming.length : 0, gap: false };
  const p = previous.map(matchKey);
  const q = incoming.map(matchKey);
  for (let k = Math.min(p.length, q.length); k > 0; k--) {
    if (mode === 'bottom') {
      for (let s = 0; s + k <= q.length; s++) {
        if (!matches(p, p.length - k, q, s, k)) continue;
        const whole = k === previous.length;
        return {
          messages: [...(whole ? incoming.slice(0, s) : []), ...previous.slice(0, previous.length - k), ...incoming.slice(s)],
          appended: incoming.length - s - k, prepended: whole ? s : 0, gap: false,
        };
      }
    } else {
      for (let s = q.length - k; s >= 0; s--) {
        if (!matches(p, 0, q, s, k)) continue;
        return { messages: [...incoming.slice(0, s), ...previous], appended: 0, prepended: s, gap: false };
      }
    }
  }
  return mode === 'bottom'
    ? { messages: [...incoming], appended: incoming.length, prepended: 0, gap: true }
    : { messages: [...previous], appended: 0, prepended: 0, gap: true };
}
