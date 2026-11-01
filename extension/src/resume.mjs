// What the panel comes back to. Closing it destroys the page, so everything else starts over each time.
// Staying connected is a setting and lives in localStorage. The last room's name is conversation data, so it stays in
// the browser's session storage, which is held in memory and never written to disk (spec 7.10).
const LIVE_KEY = 'sidechat.live';
const ROOM_KEY = 'room';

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
    const chat = (await session.get(ROOM_KEY))[ROOM_KEY];
    return typeof chat?.id === 'string' && typeof chat.title === 'string' ? chat : null;
  } catch { return null; }
}

// The old unread count is left out: those messages were read when the room was open.
export async function saveLastRoom(session, { id, title, preview, time, isSelf }) {
  try { await session.set({ [ROOM_KEY]: { id, title, preview, time, isSelf } }); } catch { /* The panel only comes back to the list. */ }
}

export async function forgetLastRoom(session) {
  try { await session.remove(ROOM_KEY); } catch { /* It is gone with the browser session anyway. */ }
}

// Connects, then goes back into the last room. A room that cannot be opened again leaves the list showing.
export async function resume({ session, connect, reopen, leave }) {
  const chat = await readLastRoom(session);
  const connected = connect();
  if (chat && !await reopen(chat, connected)) leave();
}
