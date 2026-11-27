import { mergeThread } from './thread-merge.mjs';
import { checkAttachment, MAX_ATTACHMENTS } from './compose.mjs';
import { quotedIndex } from './reply-find.mjs';

// Errors after which the room can no longer be read or written; anything else is shown and retried.
const HALT = new Set(['ROOM_UNAVAILABLE', 'ROOM_MISMATCH', 'ROOM_TOKEN_INVALID', 'DISCONNECTED', 'CONNECT_FAILED', 'TIMEOUT', 'INVALID_RESPONSE', 'FOCUS_GUARD']);
const LIST_INTERVAL = 2000;
const LIST_INTERVAL_IN_ROOM = 5000;
// A photo that failed for a passing reason is tried once more on its own; these say trying again will not help.
const NO_AUTO_RETRY = new Set(['CAPTURE_DENIED', 'IMAGE_UNAVAILABLE', 'ROOM_UNAVAILABLE', 'ROOM_TOKEN_INVALID', 'DISCONNECTED', 'TIMEOUT', 'CANCELLED']);
const RETRY_MS = 1500;

const idle = () => ({
  status: 'idle', chatId: null, title: '', members: null, messages: [], firstUnreadIndex: -1,
  draft: '', draftNotice: null, outbox: [], attachments: [], attachError: null,
  images: {}, previews: {}, dates: {}, replies: {}, replyJump: null, kept: false, loading: false, loadingOlder: false, atStart: false, error: null, canSend: false,
});

const TIMED_KINDS = new Set(['text', 'photo', 'video', 'emoticon', 'file']);
// How many pages of older messages a tap on a reply's quote reads while looking for the original.
const JUMP_PAGES = 8;
const JUMP_NOTICE_MS = 3000;

// KakaoTalk shows a time on the last message of each minute, so a room with none means a format this build cannot read.
// How a message reads when a sent one is matched against the room, as the host compares them.
const sameText = text => (text ?? '').replace(/\r\n?/g, '\n').normalize('NFC').replace(/\s+$/, '');

// The time a message sent now shows, in the clock the room's messages use (오전/오후 or 24-hour).
export function clockAt(messages, ms) {
  const date = new Date(ms);
  const hour = date.getHours();
  const minute = String(date.getMinutes()).padStart(2, '0');
  const twelve = messages.findLast(m => m.time)?.time?.trim().startsWith('오') ?? true;
  return twelve ? `${hour < 12 ? '오전' : '오후'} ${hour % 12 || 12}:${minute}` : `${hour}:${minute}`;
}

export function timesUnreadable(messages) {
  const timed = messages.filter(message => TIMED_KINDS.has(message.kind));
  return timed.length > 0 && !timed.some(message => message.time);
}

// One room at a time, driven through a messenger adapter. Every async result is checked against the
// generation it started in, so a reply from a room the user already left never touches the current one.
export class RoomModel {
  #adapter;
  #listModel;
  #setTimer;
  #clearTimer;
  #interval;
  #state = idle();
  #token = null;
  // The open room's sending context: its token, what KakaoTalk's input held, and which waiting messages to drop. A message
  // keeps the context of the room it was sent in, even after the reader moves to another room.
  #room = null;
  #generation = 0;
  #timer = null;
  #active = true;
  #halted = false;
  #nextAttachment = 0;
  #captureHelp = false;
  #captures = Promise.resolve();
  // Messages go to KakaoTalk one at a time, in the order sent.
  #sends = Promise.resolve();
  #pendingSends = 0;
  #nextOut = 0;
  // How photos went since the panel opened, for "진단 복사": counts and codes only.
  #photoStats = { ok: 0, failures: {}, slowestMs: 0 };
  #now;
  #listeners = new Set();

  constructor({ adapter, listModel, setTimer = (callback, delay) => globalThis.setTimeout(callback, delay), clearTimer = timer => globalThis.clearTimeout(timer), roomIntervalMs = 2000, now = () => Date.now() }) {
    this.#adapter = adapter;
    this.#now = now;
    this.#listModel = listModel;
    this.#setTimer = (callback, delay) => setTimer(callback, delay);
    this.#clearTimer = timer => clearTimer(timer);
    this.#interval = roomIntervalMs;
  }

  get state() {
    const s = this.#state;
    return { ...s, captureHelp: this.#captureHelp, messages: [...s.messages], attachments: [...s.attachments], images: { ...s.images }, previews: { ...s.previews }, dates: { ...s.dates }, replies: { ...s.replies }, outbox: s.outbox.map(item => ({ ...item })) };
  }
  subscribe(listener) { this.#listeners.add(listener); return () => this.#listeners.delete(listener); }
  #emit() { for (const listener of this.#listeners) listener(this.state); }
  #set(patch) { Object.assign(this.#state, patch); this.#emit(); }

  // `ready` is a connection still being made; the room shows as opening until it is there.
  // `kept` is what this room showed last time; it shows at once and the first read replaces it. Its ids belong to an
  // earlier connection, so nothing in it is captured again.
  async open(chat, ready, kept = null) {
    if (this.#state.status !== 'idle') await this.close();
    const generation = ++this.#generation;
    this.#halted = false;
    this.#state = { ...idle(), status: 'opening', chatId: chat.id, title: chat.title, loading: true };
    if (kept?.messages?.length) Object.assign(this.#state, { messages: kept.messages, images: kept.images ?? {}, dates: kept.dates ?? {}, replies: kept.replies ?? {}, kept: true });
    this.#emit();
    this.#listModel?.setListInterval(LIST_INTERVAL_IN_ROOM);
    this.#listModel?.holdSync(true);
    try {
      await ready;
      if (generation !== this.#generation) return;
      // KakaoTalk sometimes takes over a second to answer. A timeout comes before anything is opened, so trying again is safe.
      const room = await this.#adapter.openRoom(chat).catch(error => {
        if (error?.code !== 'AX_TIMEOUT' || generation !== this.#generation) throw error;
        return this.#adapter.openRoom(chat);
      });
      if (generation !== this.#generation) { void this.#adapter.closeRoom(room.roomToken, room.draft).catch(() => {}); return; }
      this.#token = room.roomToken;
      this.#room = { token: room.roomToken, generation, draftAtOpen: room.draft, stopUpTo: 0 };
      // A kept thread is not what KakaoTalk shows now, so sending waits for the first read, which tells what was sent.
      this.#set({ status: 'open', title: room.title, members: room.members, draft: this.#state.kept && this.#state.draft ? this.#state.draft : chat.draft ?? room.draft, canSend: !this.#state.kept });
      const data = await this.#adapter.readRoom(this.#token, 'bottom');
      if (generation !== this.#generation) return;
      const unread = chat.unreadCount ?? 0;
      this.#set({ messages: data.messages, loading: false, kept: false, firstUnreadIndex: unread > 0 ? Math.max(0, data.messages.length - unread) : -1, ...this.#timeCheck(data.messages) });
      this.#schedule(this.#interval);
    } catch (error) {
      if (generation === this.#generation) this.#fail(error);
    }
  }

  async close() {
    const token = this.#token;
    const draft = this.#state.draft;
    const wasOpen = this.#state.status !== 'idle';
    this.#generation++;
    this.#stop();
    this.#token = null;
    this.#state = idle();
    this.#emit();
    if (wasOpen) {
      this.#listModel?.setListInterval(LIST_INTERVAL);
      this.#listModel?.holdSync(false);
    }
    if (!token) return;
    const closeRoom = () => this.#adapter.closeRoom(token, draft).catch(() => { /* The window may already be gone. */ });
    // Messages still going out reach the room before its window closes; the next room does not wait for them.
    if (this.#pendingSends) { this.#sends = this.#sends.then(closeRoom); return; }
    await closeRoom();
  }

  setActive(active) {
    this.#active = Boolean(active);
    if (this.#active) this.#schedule(0);
    else this.#stop();
  }

  #schedule(delay) {
    this.#stop();
    if (!this.#active || !this.#token || this.#halted) return;
    const generation = this.#generation;
    this.#timer = this.#setTimer(() => {
      this.#timer = null;
      if (generation === this.#generation) void this.#poll(generation);
    }, delay);
  }

  #stop() {
    if (this.#timer === null) return;
    this.#clearTimer(this.#timer);
    this.#timer = null;
  }

  async #poll(generation) {
    // The host answers one request at a time, so a read waits while a message is going out; the send reads the room after.
    if (this.#state.outbox.some(item => item.status === 'sending')) {
      this.#schedule(this.#interval);
      return;
    }
    // A message the host confirmed was in KakaoTalk's bottom rows before this read began, so this read shows it.
    const confirmed = new Set(this.#state.outbox.filter(item => item.status === 'sent').map(item => item.id));
    try {
      const data = await this.#adapter.readRoom(this.#token, 'bottom');
      if (generation !== this.#generation || this.#halted) return;
      const merged = mergeThread(this.#state.messages, data.messages, 'bottom');
      const unread = this.#state.firstUnreadIndex;
      this.#set({ messages: merged.messages, firstUnreadIndex: merged.gap || unread < 0 ? -1 : unread + merged.prepended, ...this.#timeCheck(merged.messages),
        outbox: this.#settled(merged.messages, confirmed) });
    } catch (error) {
      if (generation !== this.#generation) return;
      this.#fail(error);
    }
    if (generation === this.#generation) this.#schedule(this.#interval);
  }

  // A send is confirmed against what the room shows, so nothing is sent in a room that cannot be read properly.
  #timeCheck(messages) {
    const unreadable = timesUnreadable(messages);
    return { error: unreadable ? 'TIME_FORMAT_UNSUPPORTED' : null, canSend: !unreadable };
  }

  #fail(error) {
    const code = typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED';
    if (HALT.has(code) || this.#state.status === 'opening') {
      this.#halted = true;
      this.#stop();
      this.#set({ status: this.#state.status === 'opening' ? 'error' : this.#state.status, error: code, canSend: false, loading: false });
    } else {
      this.#set({ error: code, loading: false });
    }
  }

  async loadOlder() {
    if (!this.#token || this.#halted || this.#state.loadingOlder || this.#state.atStart) return;
    const generation = this.#generation;
    this.#set({ loadingOlder: true });
    try {
      const data = await this.#adapter.readRoom(this.#token, 'older');
      if (generation !== this.#generation) return;
      const merged = mergeThread(this.#state.messages, data.messages, 'older');
      const unread = this.#state.firstUnreadIndex;
      this.#set({ messages: merged.messages, atStart: data.atStart, loadingOlder: false, firstUnreadIndex: unread < 0 ? -1 : unread + merged.prepended });
    } catch (error) {
      if (generation !== this.#generation) return;
      this.#set({ loadingOlder: false });
      this.#fail(error);
    }
  }

  setDraft(text) { this.#set({ draft: text, draftNotice: null }); }

  attach(files) {
    const attachments = [...this.#state.attachments];
    let attachError = null;
    for (const file of files) {
      const check = checkAttachment(file);
      if (!check.ok) { attachError = check.reason; continue; }
      if (attachments.length >= MAX_ATTACHMENTS) { attachError = 'count'; continue; }
      attachments.push({ id: `attachment-${++this.#nextAttachment}`, file, name: file.name ?? '', size: file.size, type: file.type });
    }
    this.#set({ attachments, attachError });
  }

  removeAttachment(id) { this.#set({ attachments: this.#state.attachments.filter(item => item.id !== id), attachError: null }); }

  // A message leaves the input at once and waits at the bottom of the thread until the room shows it (spec 7.21). Messages
  // go out one at a time in the order sent, photos before text; each runs once, and an unconfirmed one is shown, never
  // retried. Sending again clears earlier failures.
  send() {
    const room = this.#room;
    if (!this.#token || !room || room.token !== this.#token || !this.#state.canSend) return Promise.resolve();
    const text = this.#state.draft;
    const hasText = text.trim().length > 0;
    const photos = [...this.#state.attachments];
    if (!hasText && !photos.length) return Promise.resolve();
    // It shows as sent at once, with the time it was sent; KakaoTalk catches up in the background (2026-11-18 request).
    const item = { id: `out-${++this.#nextOut}`, seq: this.#nextOut, text: hasText ? text : '', photoCount: photos.length, status: 'sending', error: null,
      time: clockAt(this.#state.messages, this.#now()), shown: this.#shownCount(this.#state.messages, hasText ? text : '') };
    this.#set({ draft: '', attachments: [], draftNotice: null, attachError: null, outbox: [...this.#state.outbox.filter(entry => entry.status !== 'failed'), item] });
    this.#pendingSends++;
    const run = () => this.#deliver(item, photos, room).finally(() => { this.#pendingSends--; });
    // With nothing waiting the message starts now, before anything else asks the host.
    this.#sends = (this.#pendingSends === 1 ? run() : this.#sends.then(run)).catch(() => {});
    return this.#sends;
  }

  async #deliver(item, photos, room) {
    const shown = () => room.generation === this.#generation;
    const { token } = room;
    if (item.seq <= room.stopUpTo) {
      if (shown()) this.#updateOut(item.id, { status: 'failed', error: 'KAKAO_DRAFT_CHANGED' });
      return;
    }
    let status = 'sent';
    let photosSent = false;
    try {
      if (photos.length) {
        const stageIds = [];
        for (const photo of photos) stageIds.push((await this.#adapter.stagePhoto(token, photo.file)).stageId);
        const result = await this.#adapter.sendPhotos(token, stageIds);
        photosSent = true;
        if (result.status !== 'sent') status = 'unconfirmed';
      }
      if (item.text) {
        const result = await this.#adapter.sendText(token, item.text, room.draftAtOpen);
        if (result.status === 'draftChanged') {
          // Someone changed KakaoTalk's input there: what it holds comes back to the input, and nothing waiting is sent.
          room.draftAtOpen = result.draft;
          room.stopUpTo = this.#nextOut;
          if (shown()) this.#set({ draft: result.draft, draftNotice: 'KAKAO_DRAFT_CHANGED', outbox: this.#state.outbox.filter(entry => entry.id !== item.id) });
          return;
        }
        room.draftAtOpen = '';
        if (result.status !== 'sent') status = 'unconfirmed';
      }
      if (!shown()) return;
      this.#updateOut(item.id, { status });
      this.#schedule(0);
    } catch (error) {
      if (!shown()) return;
      this.#updateOut(item.id, { status: 'failed', error: typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED' });
      // What did not go comes back to an empty composer, so it can be sent again by hand.
      if (item.text && !this.#state.draft) this.#set({ draft: item.text });
      if (photos.length && !photosSent && !this.#state.attachments.length) this.#set({ attachments: photos });
      if (error?.code === 'ROOM_MISMATCH') this.#fail(error);
    }
  }

  #updateOut(id, patch) { this.#set({ outbox: this.#state.outbox.map(entry => (entry.id === id ? { ...entry, ...patch } : entry)) }); }

  // How many of my messages the room shows that this one would match: its text, or for photos alone, my photos.
  #shownCount(messages, text) {
    const target = sameText(text);
    return messages.filter(message => message.mine && (text ? message.kind === 'text' && sameText(message.text) === target : message.kind === 'photo')).length;
  }

  // A confirmed message goes with the read that followed its confirmation. Any other waits until the room shows one
  // more matching message than it did when sent; two equal messages each need their own.
  #settled(messages, confirmed) {
    const used = new Map();
    return this.#state.outbox.filter(item => {
      if (confirmed.has(item.id)) return false;
      if (item.status === 'failed') return true;
      const key = `${item.text ? 't' : 'p'}:${sameText(item.text)}`;
      const taken = used.get(key) ?? 0;
      if (this.#shownCount(messages, item.text) > item.shown + taken) { used.set(key, taken + 1); return false; }
      return true;
    });
  }

  async showInKakao(itemId) {
    if (this.#state.kept) return;
    if (!this.#token) return;
    try { await this.#adapter.showInKakao(this.#token, itemId); }
    catch (error) { this.#set({ error: typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED' }); }
  }

  get photoStats() { return { ...this.#photoStats, failures: { ...this.#photoStats.failures } }; }

  #setImage(imageId, entry) {
    const images = { ...this.#state.images };
    if (entry) images[imageId] = entry;
    else delete images[imageId];
    this.#set({ images });
  }

  // `wanted` says whether the photo is still in view when its turn comes; one scrolled away waits until it shows again.
  // A photo that failed is tried again when asked (whatever the view says), and once on its own unless the reason says
  // that cannot help.
  async ensureImage(imageId, retry = false, wanted = () => true) {
    if (this.#state.kept) return;
    const existing = this.#state.images[imageId];
    const again = existing?.status === 'error' && (retry || (existing.tries < 2 && !NO_AUTO_RETRY.has(existing.code)));
    if (!this.#token || (existing && !again)) return;
    const generation = this.#generation;
    const tries = (existing?.tries ?? 0) + 1;
    this.#setImage(imageId, { status: 'loading', tries });
    return this.#inTurn(generation, async () => {
      if (!retry && !wanted()) { this.#setImage(imageId, existing?.status === 'error' ? existing : null); return; }
      const started = this.#now();
      let entry;
      try {
        const image = await this.#whenFree(generation, () => this.#adapter.getImage(this.#token, imageId));
        entry = { status: 'ready', url: `data:${image.mime};base64,${image.base64}`, width: image.width, height: image.height };
        this.#photoStats.ok++;
        this.#photoStats.slowestMs = Math.max(this.#photoStats.slowestMs, this.#now() - started);
      } catch (error) {
        const code = typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED';
        entry = { status: 'error', code, tries };
        if (code !== 'CANCELLED') this.#photoStats.failures[code] = (this.#photoStats.failures[code] ?? 0) + 1;
      }
      if (generation !== this.#generation) return;
      this.#setImage(imageId, entry);
      if (entry.status === 'error' && tries < 2 && !NO_AUTO_RETRY.has(entry.code)) {
        this.#setTimer(() => { if (generation === this.#generation && wanted()) void this.ensureImage(imageId, false, wanted); }, RETRY_MS);
      }
    });
  }

  // The host answers in order, so a burst of captures would keep a click or a send waiting for seconds. Run one at a
  // time, anything else only waits for the capture under way.
  #inTurn(generation, job) {
    // A message going out comes before any capture still waiting its turn.
    this.#captures = this.#captures.then(() => this.#sends).then(() => (generation === this.#generation ? job() : undefined));
    return this.#captures;
  }

  // While KakaoTalk is in front the host will not scroll the window the user is looking at, so a capture that needs
  // to waits here for the user to come back.
  async #whenFree(generation, capture) {
    for (;;) {
      try { return await capture(); } catch (error) {
        if (error?.code !== 'KAKAO_IN_USE') throw error;
        await new Promise(resolve => this.#setTimer(resolve, this.#interval));
        if (generation !== this.#generation) throw error;
      }
    }
  }

  // Opens System Settings at Screen Recording on the user's click; afterwards photos explain the next step.
  async openCaptureSettings() {
    try { await this.#adapter.openCaptureSettings(); }
    catch (error) { this.#set({ error: typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED' }); return; }
    this.#captureHelp = true;
    this.#emit();
  }

  // Date dividers carry no readable text; their label is read from a capture once per divider.
  async ensureDate(itemId, wanted = () => true) {
    if (this.#state.kept) return;
    if (!this.#token || this.#state.dates[itemId]) return;
    const generation = this.#generation;
    this.#set({ dates: { ...this.#state.dates, [itemId]: { status: 'loading' } } });
    return this.#inTurn(generation, async () => {
      if (!wanted()) {
        const { [itemId]: _, ...dates } = this.#state.dates;
        this.#set({ dates });
        return;
      }
      let entry;
      try { entry = { status: 'ready', text: (await this.#whenFree(generation, () => this.#adapter.getDate(this.#token, itemId))).text }; }
      catch { entry = { status: 'fallback' }; }
      if (generation === this.#generation) this.#set({ dates: { ...this.#state.dates, [itemId]: entry } });
    });
  }

  // A reply's bubble shows whom it answers and what, but only as a picture; that part is read once per reply, with
  // one more try a moment later if KakaoTalk was not ready.
  async ensureReply(replyId, wanted = () => true, retry = false) {
    if (this.#state.kept) return;
    const existing = this.#state.replies[replyId];
    if (!this.#token || (existing && !(retry && existing.status === 'fallback'))) return;
    const generation = this.#generation;
    const tries = (existing?.tries ?? 0) + 1;
    this.#set({ replies: { ...this.#state.replies, [replyId]: { status: 'loading', tries } } });
    return this.#inTurn(generation, async () => {
      if (!wanted()) {
        const { [replyId]: _, ...replies } = this.#state.replies;
        this.#set({ replies });
        return;
      }
      let entry;
      try {
        const { to, quote } = await this.#whenFree(generation, () => this.#adapter.getReply(this.#token, replyId));
        entry = { status: 'ready', to, quote };
      } catch { entry = { status: 'fallback', tries }; }
      if (generation !== this.#generation) return;
      this.#set({ replies: { ...this.#state.replies, [replyId]: entry } });
      if (entry.status === 'fallback' && tries < 2) {
        this.#setTimer(() => { if (generation === this.#generation && wanted()) void this.ensureReply(replyId, wanted, true); }, RETRY_MS);
      }
    });
  }

  // A tap on a reply's quote looks for the message it answers among those read, then reads older pages, a few at most.
  // Resolves to that message's index, or -1 with a short notice.
  async findQuoted(replyId) {
    const entry = this.#state.replies[replyId];
    if (!this.#token || this.#state.kept || entry?.status !== 'ready' || this.#state.replyJump?.status === 'finding') return -1;
    const generation = this.#generation;
    this.#set({ replyJump: { replyId, status: 'finding' } });
    for (let page = 0; ; page++) {
      const messages = this.#state.messages;
      const index = quotedIndex(messages, messages.findIndex(m => m.replyId === replyId), entry);
      if (generation !== this.#generation) return -1;
      if (index >= 0) { this.#set({ replyJump: null }); return index; }
      if (page >= JUMP_PAGES || this.#state.atStart || this.#halted) break;
      await this.loadOlder();
      if (generation !== this.#generation) return -1;
      if (this.#state.error) break;
    }
    this.#set({ replyJump: { replyId, status: 'missing' } });
    this.#setTimer(() => { if (generation === this.#generation && this.#state.replyJump?.status === 'missing') this.#set({ replyJump: null }); }, JUMP_NOTICE_MS);
    return -1;
  }

  async ensurePreview(url) {
    if (this.#state.previews[url]) return;
    const generation = this.#generation;
    this.#set({ previews: { ...this.#state.previews, [url]: { status: 'loading' } } });
    let entry;
    try {
      const preview = await this.#adapter.getLinkPreview(url);
      entry = { status: 'ready', ...preview, image: preview.image && `data:${preview.image.mime};base64,${preview.image.base64}` };
    } catch {
      entry = { status: 'fallback' };
    }
    if (generation === this.#generation) this.#set({ previews: { ...this.#state.previews, [url]: entry } });
  }

  dispose() { void this.close(); this.#listeners.clear(); }
}
