import { mockConversation } from './mock-data.mjs';

// Synthetic messenger adapter for the offline sample and the web preview. Nothing here comes from an account.
const base = { sender: null, time: null, text: null, unreadCount: null, imageId: null, itemId: null, width: null, height: null, urls: [], images: [] };
const photoSvg = hue => btoa(`<svg xmlns="http://www.w3.org/2000/svg" width="480" height="360"><defs><linearGradient id="g" x2="0" y2="1"><stop offset="0" stop-color="hsl(${hue} 70% 72%)"/><stop offset="1" stop-color="hsl(${hue + 40} 60% 52%)"/></linearGradient></defs><rect width="480" height="360" fill="url(#g)"/><circle cx="330" cy="140" r="46" fill="#fff" opacity=".7"/><path d="M0 300 140 170l90 90 70-60 180 160H0Z" fill="#0003"/></svg>`);

function convert(chatId) {
  const sample = mockConversation(chatId).map(m => ({ ...base, kind: 'text', mine: m.mine, sender: m.mine ? null : m.sender, time: m.time, text: m.text, unreadCount: m.mine ? 1 : 0 }));
  if (chatId !== 'mock-1') return [{ ...base, kind: 'date', mine: false, text: '오늘' }, ...sample];
  return [
    { ...base, kind: 'date', mine: false, itemId: 'mock-date-1' },
    { ...base, kind: 'system', mine: false, text: '샘플 동료님이 들어왔습니다.' },
    sample[0],
    { ...base, kind: 'text', mine: false, sender: '샘플 동료', time: null, text: '회의에서 나온 이야기를 정리해 보면, 화면 구성은 지금처럼 단순하게 두고 글자는 낱말 가운데에서 끊기지 않게 하자는 의견이 많았어요.', unreadCount: 0 },
    { ...base, kind: 'text', mine: false, sender: '샘플 동료', time: '오후 2:39', text: 'https://example.com/articles/2026/11/sidechat-preview-check?utm_source=sample&utm_medium=preview', unreadCount: 0, urls: ['https://example.com/articles/2026/11/sidechat-preview-check?utm_source=sample&utm_medium=preview'] },
    { ...base, kind: 'photo', mine: false, sender: '샘플 동료', time: '오후 2:39', unreadCount: 0, imageId: 'mock-photo-1', itemId: 'mock-item-1', width: 240, height: 180 },
    sample[1],
    { ...base, kind: 'text', mine: true, time: '오후 2:40', text: 'https://example.com/articles/2026/11/sidechat-preview-check', unreadCount: 1, urls: ['https://example.com/articles/2026/11/sidechat-preview-check'] },
    { ...base, kind: 'photo', mine: true, time: '오후 2:40', unreadCount: 1, imageId: 'mock-b1', itemId: 'mock-b1', width: 255, height: 255,
      images: [{ imageId: 'mock-b1', x: 0, y: 0, width: 127, height: 255 }, { imageId: 'mock-b2', x: 128, y: 0, width: 127, height: 127 }, { imageId: 'mock-b3', x: 128, y: 128, width: 127, height: 127 }] },
    { ...base, kind: 'emoticon', mine: false, sender: '샘플 동료', time: '오후 2:41', unreadCount: 0, itemId: 'mock-item-2' },
    { ...base, kind: 'emoticon', mine: false, sender: '샘플 동료', time: '오후 2:41', text: '반가워요! 잘 부탁해요', unreadCount: 0, itemId: 'mock-item-3' },
    { ...base, kind: 'file', mine: false, sender: '샘플 동료', time: '오후 2:41', text: '회의자료.pdf', unreadCount: 0 },
    // A channel's card: its head picture as a photo, then its text with buttons (spec 7.27, 7.36).
    { ...base, kind: 'photo', mine: false, sender: '샘플 채널', time: '오후 2:41', unreadCount: 0, imageId: 'mock-card-1', itemId: 'mock-card-1', width: 212, height: 107 },
    { ...base, kind: 'text', mine: false, sender: '샘플 채널', time: '오후 2:41', text: '알림톡 도착\n예약 상품\n예약 매장  샘플 매장\n픽업 기간  2026/11/30까지\n픽업 기간에만 받을 수 있습니다.', unreadCount: 0, itemId: 'mock-card-2', buttons: true },
    { ...base, kind: 'text', mine: false, sender: '샘플 동료', time: '오후 2:41', text: `긴 공지 예시예요. ${'내용이 길면 카카오톡은 앞부분만 보여 줘요. '.repeat(8)}...`, unreadCount: 0, itemId: 'mock-item-4' },
    sample[2],
    // My photos in one minute: KakaoTalk shows the time only beside the last, and sizes each photo itself.
    { ...base, kind: 'photo', mine: true, time: null, unreadCount: 0, imageId: 'mock-photo-2', itemId: 'mock-item-5', width: 183, height: 122 },
    { ...base, kind: 'photo', mine: true, time: '오후 2:42', unreadCount: 0, imageId: 'mock-photo-3', itemId: 'mock-item-6', width: 183, height: 122 },
    { ...base, kind: 'photo', mine: true, time: '오후 2:42', unreadCount: 0, imageId: 'mock-photo-4', itemId: 'mock-item-7', width: 87, height: 87 },
    // A reply: KakaoTalk draws whom it answers and the quote, which the panel reads once in view.
    { ...base, kind: 'text', mine: true, time: '오후 2:43', text: '네, 내일 봬요.', unreadCount: 0, replyId: 'mock-reply-1' },
  ];
}

export function createMockAdapter({ delay = ms => new Promise(resolve => setTimeout(resolve, ms)) } = {}) {
  const rooms = new Map();
  const older = [{ ...base, kind: 'date', mine: false, text: '어제' }, { ...base, kind: 'text', mine: false, sender: '샘플 동료', time: '오후 6:02', text: '어제 이야기한 내용 정리해 둘게요.', unreadCount: 0 }];
  return {
    async openRoom(chat) { await delay(600); rooms.set(`mock-${chat.id}`, { messages: convert(chat.id), olderLoaded: false }); return { roomToken: `mock-${chat.id}`, title: chat.title, members: chat.isSelf ? null : 3, draft: chat.id === 'mock-3' ? '이어서 쓰던 글' : '' }; },
    async readRoom(token, position) {
      const room = rooms.get(token);
      if (position === 'older') { await delay(500); const result = room.olderLoaded ? [] : [...older, ...room.messages.slice(0, 2)]; room.olderLoaded = true; return { messages: result, atStart: true }; }
      return { messages: room.messages.slice(-30), atStart: false };
    },
    async getImage(token, imageId) { await delay(300); return { mime: 'image/svg+xml', base64: photoSvg(imageId.length * 37 % 360), width: 480, height: 360 }; },
    async showInKakao() { return { shown: true }; },
    async getDate() { await delay(300); return { text: '2026년 10월 30일 목요일' }; },
    async getReply() { await delay(300); return { to: '샘플 동료', quote: '좋아요. 내일 이어서 정리해요.' }; },
    async getLinkPreview(url) { await delay(300); return { url, title: '합성 기사 제목', description: '미리보기 화면을 확인하기 위한 가상 설명이에요.', siteName: 'example.com', image: null }; },
    async sendText(token, text) { await delay(400); rooms.get(token).messages.push({ ...base, kind: 'text', mine: true, time: '지금', text, unreadCount: 1 }); return { status: 'sent', draft: null }; },
    async stagePhoto(token, file) { return { stageId: `stage-${file.name?.length ?? 0}-${Math.random().toString(36).slice(2, 8)}` }; },
    async sendPhotos(token, stageIds) { await delay(500); for (const id of stageIds) rooms.get(token).messages.push({ ...base, kind: 'photo', mine: true, time: '지금', unreadCount: 1, imageId: `mock-${id}`, width: 240, height: 180 }); return { status: 'sent' }; },
    async closeRoom() { return { closed: true }; },
    async openCaptureSettings() { return { opened: true }; },
  };
}
