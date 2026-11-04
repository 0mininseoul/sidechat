// The full room list, kept in KakaoTalk's order. KakaoTalk moves a room to the top when a message arrives, so a live
// read of the top rows reorders what the sync found. Rooms have no stable id here and many share a name, so a room
// is recognized by its name, preview and time together.
// The list is read 30 rooms at a time, and only as far as the reader goes (spec 7.20): reading it all on opening
// scrolled KakaoTalk's own list to its end. 30 rooms are about two KakaoTalk screens, so a page takes one move down and
// one back up, and two panel screens, so the first page fills the view with the next screen ready.
export const PAGE_ROOMS = 30;
const SELF_CHAT_NAME = '나와의 채팅';

const sameRoom = (a, b) => a.title === b.title && a.isSelf === b.isSelf;
const sameRow = (a, b) => sameRoom(a, b) && a.time === b.time && a.preview === b.preview;

// An id ends with the room's row, which the host starts from when it looks for the room to open it.
const numbered = chats => chats.map((chat, row) => ({ ...chat, id: chat.id.replace(/\d+$/, String(row)) }));

// A room with a new message has a new preview, so its old row can only be told by a name nothing else has.
// With several candidates all of them stay: a stale row goes away at the next sync, a lost room would not come back.
export function mergeTop(chats, top) {
  const rest = [...chats];
  for (const chat of top) {
    let found = rest.findIndex(other => sameRow(other, chat));
    if (found < 0) {
      const named = rest.filter(other => sameRoom(other, chat));
      if (named.length === 1) found = rest.indexOf(named[0]);
    }
    if (found >= 0) rest.splice(found, 1);
  }
  return numbered([...top, ...rest]);
}

// A message arriving mid-sync pushes rows down, so a page can start with the rows the last one ended with.
function repeatedRows(chats, page) {
  for (let size = Math.min(chats.length, page.length); size > 0; size--) {
    const tail = chats.slice(-size);
    if (tail.every((chat, index) => sameRow(chat, page[index]))) return size;
  }
  return 0;
}

export function appendPage(chats, page) {
  return numbered([...chats, ...page.slice(repeatedRows(chats, page))]);
}

// How many rooms have this name, known only once the whole list has been read.
export function titleRows(chats, title, synced) {
  return synced ? chats.filter(chat => chat.title === title).length || null : null;
}

export function findRooms(chats, query) {
  const needle = query.trim().toLowerCase();
  if (!needle) return chats;
  return chats.filter(chat => chat.title.toLowerCase().includes(needle) || (chat.isSelf && SELF_CHAT_NAME.includes(needle)));
}
