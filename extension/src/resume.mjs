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
