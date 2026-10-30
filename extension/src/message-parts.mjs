// What a message shows, in order. An emoticon message may also carry text sent with it in the same
// message; the emoticon itself is never drawn, only a button that shows it in KakaoTalk.
export function messageParts(m) {
  const text = () => ({ type: 'text', text: m.text ?? '', url: m.urls[0] ?? null });
  switch (m.kind) {
    case 'text': return [text()];
    case 'emoticon': return [{ type: 'emoticon', itemId: m.itemId }, ...(m.text ? [text()] : [])];
    case 'photo': return [{ type: 'photo' }];
    case 'video': return [{ type: 'video' }];
    case 'file': return [{ type: 'file', name: m.text ?? '' }];
    default: return [{ type: 'unknown' }];
  }
}
