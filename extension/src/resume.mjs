// What the panel comes back to. Closing it destroys the page, so everything else starts over each time.
// Staying connected is a setting and lives in localStorage. The last room and the text being written in it are
// conversation data, so they stay in the browser's session storage, which is held in memory and never written to disk
// (spec 7.10).
const LIVE_KEY = 'sidechat.live';
const ROOM_KEY = 'room';
const DRAFT_KEY = 'draft';

export function readLive(storage) {
  try { return storage.getItem(LIVE_KEY) === '1'; } catch { return false; }
}

export function saveLive(storage, live) {
  try {
    if (live) storage.setItem(LIVE_KEY, '1');
    else storage.removeItem(LIVE_KEY);
  } catch { /* The panel only starts offline next time. */ }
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
