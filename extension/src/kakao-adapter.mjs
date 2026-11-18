import { PHOTO_TYPES } from './compose.mjs';

// The KakaoTalk implementation of the messenger adapter: each action is exactly one protocol command.
let sendCounter = 0;
const nextRequestId = () => `send-${Date.now().toString(36)}-${++sendCounter}`;

async function toBase64(blob) {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(binary);
}

export function createKakaoAdapter(bridge) {
  return {
    openRoom: chat => bridge.request('openRoom', { chatId: chat.id, title: chat.title, preview: chat.preview, time: chat.time, titleRows: chat.titleRows ?? null }),
    readRoom: (roomToken, position) => bridge.request('getRoomMessages', { roomToken, position }),
    getImage: (roomToken, imageId) => bridge.request('getRoomImage', { roomToken, imageId }),
    showInKakao: (roomToken, itemId) => bridge.request('showInKakao', { roomToken, itemId }),
    getDate: (roomToken, itemId) => bridge.request('getRoomDate', { roomToken, itemId }),
    getReply: (roomToken, itemId) => bridge.request('getRoomReply', { roomToken, itemId }),
    getLinkPreview: url => bridge.request('getLinkPreview', { url }),
    sendText: (roomToken, text, draftAtOpen) => bridge.request('sendMessage', { roomToken, text, draftAtOpen, requestId: nextRequestId() }),
    stagePhoto: async (roomToken, file) => bridge.request('stagePhoto', { roomToken, format: PHOTO_TYPES[file.type], base64: await toBase64(file) }),
    sendPhotos: (roomToken, stageIds) => bridge.request('sendPhotos', { roomToken, stageIds, requestId: nextRequestId() }),
    closeRoom: (roomToken, draft) => bridge.request('closeRoom', { roomToken, draft }),
    openCaptureSettings: () => bridge.request('openCaptureSettings'),
  };
}
