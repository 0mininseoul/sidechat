// What the panel comes back to. Closing it destroys the page, so everything else starts over each time.
// The panel connects on its own unless the user disconnected it; that choice lives in localStorage. The last room and the text being written in it are
// conversation data, so they stay in the browser's session storage, which is held in memory and never written to disk
// (spec 7.10).
const LIVE_KEY = 'sidechat.live';
const TAB_KEY = 'sidechat.tab';
const ROOM_KEY = 'room';
const DRAFT_KEY = 'draft';
const LIST_KEY = 'list';
const KEPT_ROOMS = 300;

export function readLive(storage) {
  try { return storage.getItem(LIVE_KEY) !== '0'; } catch { return false; }
}

export function saveLive(storage, live) {
  try { storage.setItem(LIVE_KEY, live ? '1' : '0'); } catch { /* The panel only starts as it did before. */ }
}

// Which of KakaoTalk's two lists the panel shows is a setting, like the theme.
export function readTab(storage) {
  try { return storage.getItem(TAB_KEY) === 'openChats' ? 'openChats' : 'chats'; } catch { return 'chats'; }
}

export function saveTab(storage, tab) {
  try { storage.setItem(TAB_KEY, tab); } catch { /* The panel only opens on the chats list next time. */ }
}

export async function readLastRoom(session) {
  try {
    const stored = await session.get([ROOM_KEY, DRAFT_KEY]);
    const chat = stored[ROOM_KEY];
    if (typeof chat?.id !== 'string' || typeof chat.title !== 'string') return null;
    return typeof stored[DRAFT_KEY] === 'string' ? { ...chat, draft: stored[DRAFT_KEY] } : chat;
  } catch { return null; }
}

// The old unread count is left out: those messages were read when the room was open.
export async function saveLastRoom(session, { id, title, preview, time, isSelf }) {
  try { await session.set({ [ROOM_KEY]: { id, title, preview, time, isSelf } }); } catch { /* The panel only comes back to the list. */ }
}

// Text typed in the panel reaches KakaoTalk only when the room is closed, and closing the panel gives that no chance to
// run (measured 2026-11-01), so it is kept as it changes.
export async function saveDraft(session, draft) {
  try { await session.set({ [DRAFT_KEY]: draft }); } catch { /* The text only stays in the panel. */ }
}

// The list last shown, so a panel opened again shows it at once while the first read is under way (2026-11-26 user
// request). Like the last room it is conversation data and stays in session storage, in memory only.
export async function saveCachedList(session, { tab, chats, rowCount }) {
  try { await session.set({ [LIST_KEY]: { tab, chats: chats.slice(0, KEPT_ROOMS), rowCount: rowCount ?? null } }); } catch { /* The next panel only waits for its first read. */ }
}

export async function readCachedList(session) {
  try {
    const kept = (await session.get(LIST_KEY))[LIST_KEY];
    if (!kept || !Array.isArray(kept.chats) || typeof kept.tab !== 'string') return null;
    return kept;
  } catch { return null; }
}

// Rooms opened lately, so a room opened again shows what it showed at once while KakaoTalk opens it (2026-11-26 user
// request): the last 60 messages of the 6 latest rooms, with the dates and quotes read and photos up to 600 KB a room.
// Session storage holds them in memory only and keeps 10 MB for the extension.
const ROOMS_KEY = 'rooms';
const KEPT_ROOM_COUNT = 6;
const KEPT_MESSAGES = 60;
const KEPT_PHOTO_BYTES = 150_000;
const KEPT_ROOM_PHOTO_BYTES = 600_000;

export async function saveCachedRoom(session, key, { messages, images = {}, dates = {}, replies = {} }, at = Date.now()) {
  try {
    const kept = messages.slice(-KEPT_MESSAGES);
    const ids = new Set(kept.flatMap(m => [m.imageId, m.itemId, m.replyId, ...(m.images ?? []).map(i => i.imageId)]).filter(Boolean));
    const pick = map => Object.fromEntries(Object.entries(map).filter(([id, entry]) => ids.has(id) && entry?.status === 'ready'));
    let room = 0;
    const photos = {};
    // The newest photos first, while they fit.
    for (const [id, entry] of Object.entries(pick(images)).reverse()) {
      const size = entry.url?.length ?? 0;
      if (size > KEPT_PHOTO_BYTES || room + size > KEPT_ROOM_PHOTO_BYTES) continue;
      photos[id] = entry;
      room += size;
    }
    const rooms = { ...((await session.get(ROOMS_KEY))[ROOMS_KEY] ?? {}), [key]: { at, messages: kept, images: photos, dates: pick(dates), replies: pick(replies) } };
    const latest = Object.entries(rooms).sort((a, b) => b[1].at - a[1].at).slice(0, KEPT_ROOM_COUNT);
    await session.set({ [ROOMS_KEY]: Object.fromEntries(latest) });
  } catch { /* The room only waits for KakaoTalk next time. */ }
}

export async function readCachedRoom(session, key) {
  try {
    const kept = (await session.get(ROOMS_KEY))[ROOMS_KEY]?.[key];
    if (!kept || !Array.isArray(kept.messages) || !kept.messages.length) return null;
    return { messages: kept.messages, images: kept.images ?? {}, dates: kept.dates ?? {}, replies: kept.replies ?? {} };
  } catch { return null; }
}

export async function forgetLastRoom(session) {
  try { await session.remove([ROOM_KEY, DRAFT_KEY]); } catch { /* It is gone with the browser session anyway. */ }
}

// These say to try again later, not that the room is gone, so the room and its text stay remembered.
const KEPT_ROOM_ERRORS = new Set(['ROOM_LIST_PENDING', 'HOST_BUSY']);

// Connects, then goes back into the last room. A room that cannot be opened again leaves the list showing.
export async function resume({ session, connect, reopen, leave, keep }) {
  const chat = await readLastRoom(session);
  const connected = connect();
  if (!chat) return;
  const room = await reopen(chat, connected);
  if (room.status !== 'error') return;
  if (KEPT_ROOM_ERRORS.has(room.error)) keep(chat, room.error);
  else leave();
}
