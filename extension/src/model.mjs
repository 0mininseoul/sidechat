import { PAGE_ROOMS, appendPage, mergeTop } from './chat-index.mjs';
import { BridgeError, MAX_PAGE_ROOMS, versionProblem } from './protocol.mjs';

const PAGE_GAP_MS = 30;
// KakaoTalk's two lists, picked with the buttons over its chat list.
export const CHAT_TABS = ['chats', 'openChats'];
const HOST_BUSY_WAIT_MS = 1000;
const HOST_BUSY_TRIES = 8;

export class SidechatModel {
  #bridge;
  #listeners = new Set();
  #generation = 0;
  #disposed = false;
  #unsubscribe;
  #setTimer;
  #clearTimer;
  #liveInterval;
  #extensionVersion;
  #sampleChats;
  #liveTimer = null;
  #active = true;
  #nextRow = 0;
  // How far down the list the panel wants rooms: a page to start with, more as the reader nears the end, all for a search.
  #wanted = PAGE_ROOMS;
  #syncHeld = false;
  #slowRead = false;
  // The other tab's list, kept while it is not showing so switching back is instant.
  #stash = new Map();
  // lists: KakaoTalk keeps open chats in a list of their own ('split'), in the one chat list ('single'), or not known yet.
  #state = { source: 'kakao-visible', tab: 'chats', lists: null, chats: [], selectedId: null, connection: 'offline', listOrigin: null, observedAt: null, loading: false, error: null, capabilities: [], rowCount: null, synced: false, paging: false };
  // The list the person picked; with one list it waits for KakaoTalk to split them again.
  #pickedTab = 'chats';

  constructor({ bridge, setTimer = (callback, delay) => globalThis.setTimeout(callback, delay), clearTimer = timer => globalThis.clearTimeout(timer), liveIntervalMs = 2000, extensionVersion = '0.0.0', sampleChats = null, tab = 'chats' }) {
    this.#bridge = bridge;
    this.#extensionVersion = extensionVersion;
    // Samples exist only in the web preview and the tests.
    this.#sampleChats = sampleChats;
    if (CHAT_TABS.includes(tab)) this.#state.tab = this.#pickedTab = tab;
    if (sampleChats) Object.assign(this.#state, { source: 'mock', chats: sampleChats(this.#state.tab), selectedId: 'mock-1', listOrigin: 'offline' });
    this.#setTimer = (callback, delay) => setTimer(callback, delay);
    this.#clearTimer = timer => clearTimer(timer);
    this.#liveInterval = liveIntervalMs;
    this.#unsubscribe = bridge.onDisconnect(code => {
      this.#generation++;
      this.#stopLive();
      this.#clear();
      this.#state.connection = 'offline';
      this.#state.capabilities = [];
      this.#state.lists = null;
      this.#state.error = code;
      this.#emit();
    });
  }

  // The list the last panel showed, shown at once while this one connects; the first read replaces it.
  showCached({ tab, chats, rowCount }) {
    if (this.#disposed || this.#state.source !== 'kakao-visible' || tab !== this.#state.tab || !Array.isArray(chats) || !chats.length || this.#state.chats.length) return;
    const rooms = chats.filter(chat => chat && typeof chat.id === 'string' && typeof chat.title === 'string');
    if (!rooms.length) return;
    Object.assign(this.#state, { chats: rooms, rowCount: Number.isInteger(rowCount) ? rowCount : null, listOrigin: 'cache', selectedId: rooms[0].id });
    this.#emit();
  }

  get state() { return { ...this.#state, chats: this.#state.chats.map(chat => ({ ...chat })), capabilities: [...this.#state.capabilities] }; }
  subscribe(listener) { this.#listeners.add(listener); return () => this.#listeners.delete(listener); }
  #emit() { if (!this.#disposed) for (const listener of this.#listeners) listener(this.state); }
  #clear() {
    Object.assign(this.#state, { chats: [], selectedId: null, observedAt: null, listOrigin: null, loading: false, error: null, rowCount: null, synced: false, paging: false });
    this.#nextRow = 0;
    this.#wanted = PAGE_ROOMS;
    this.#slowRead = false;
    this.#stash.clear();
  }

  // Only a host that says so can switch KakaoTalk's list; with an older one the panel shows whatever KakaoTalk shows.
  #switchesTabs() { return this.#state.source === 'kakao-visible' && this.#state.capabilities.includes('setChatTab'); }
  // A host that can say whether KakaoTalk splits open chats out; with one list there is nothing to pick (spec 7.17).
  #asksLists() { return this.#state.source === 'kakao-visible' && this.#state.capabilities.includes('getChatLists'); }
  #picksTab() { return this.#switchesTabs() && this.#state.lists !== 'single'; }
  get canSwitchTabs() { return this.#state.source === 'mock' || (this.#state.connection === 'connected' && this.#picksTab()); }

  async setTab(tab) {
    if (this.#disposed || !CHAT_TABS.includes(tab) || tab === this.#state.tab || !this.canSwitchTabs) return;
    this.#pickedTab = tab;
    const { chats, rowCount, synced, observedAt } = this.#state;
    this.#stash.set(this.#state.tab, { chats, rowCount, synced, observedAt, nextRow: this.#nextRow });
    const kept = this.#stash.get(tab) ?? { chats: this.#state.source === 'mock' ? this.#sampleChats(tab) : [], rowCount: null, synced: false, observedAt: null, nextRow: 0 };
    this.#stash.delete(tab);
    const generation = ++this.#generation;
    this.#stopLive();
    this.#nextRow = kept.nextRow;
    this.#wanted = Math.max(PAGE_ROOMS, kept.nextRow);
    this.#slowRead = false;
    Object.assign(this.#state, { tab, chats: kept.chats, rowCount: kept.rowCount, synced: kept.synced, observedAt: kept.observedAt, error: null, selectedId: kept.chats[0]?.id ?? null });
    this.#emit();
    if (this.#state.source === 'mock') return;
    await this.#tellTab(tab, generation);
    if (!this.#disposed && generation === this.#generation) this.#scheduleLive(0);
  }

  // A failed switch leaves KakaoTalk on its own tab; reads say which one they show.
  async #tellTab(tab, generation) {
    try { await this.#bridge.request('setChatTab', { tab }); } catch (error) {
      if (this.#disposed || generation !== this.#generation || error?.code === 'CANCELLED') return;
      this.#state.error = typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED';
      this.#emit();
    }
  }

  // Asks whether KakaoTalk keeps one chat list or two. One list shows as 채팅 with no toggle; when the lists split again
  // the person's pick comes back. An answer the host cannot give yet changes nothing.
  async #learnLists(generation) {
    let lists;
    try { ({ lists } = await this.#bridge.request('getChatLists')); } catch { return; }
    if (this.#disposed || generation !== this.#generation || lists === null || lists === this.#state.lists) return;
    const was = this.#state.lists;
    this.#state.lists = lists;
    this.#stash.clear();
    if (lists === 'single') this.#state.tab = 'chats';
    else if (was === 'single' && this.#pickedTab !== this.#state.tab) {
      this.#nextRow = 0;
      this.#wanted = PAGE_ROOMS;
      Object.assign(this.#state, { tab: this.#pickedTab, chats: [], rowCount: null, synced: false, observedAt: null, selectedId: null });
    }
    this.#emit();
  }

  async #learnThenTell(generation) {
    await this.#learnLists(generation);
    if (!this.#disposed && generation === this.#generation && this.#picksTab()) await this.#tellTab(this.#state.tab, generation);
  }

  setSource(source) {
    if (this.#disposed || !['mock', 'kakao-visible'].includes(source) || source === this.#state.source || (source === 'mock' && !this.#sampleChats)) return;
    this.#generation++;
    this.#stopLive();
    this.#bridge.cancelPending();
    if (this.#state.connection === 'connecting') this.#bridge.disconnect();
    this.#clear();
    this.#state.source = source;
    this.#emit();
  }

  async connect() {
    if (this.#disposed || this.#state.connection === 'connecting' || this.#state.connection === 'connected') return;
    const generation = ++this.#generation;
    const kept = this.#state.listOrigin === 'cache' ? { chats: this.#state.chats, rowCount: this.#state.rowCount, selectedId: this.#state.selectedId } : null;
    this.#clear();
    // A list kept from the last panel stays on screen until the first read replaces it.
    if (kept) Object.assign(this.#state, kept, { listOrigin: 'cache' });
    this.#state.lists = null;
    this.#state.connection = 'connecting';
    this.#state.loading = true;
    this.#emit();
    try {
      this.#bridge.connect();
      const hello = await this.#bridge.request('hello');
      if (this.#disposed || generation !== this.#generation) return;
      const problem = versionProblem(hello, this.#extensionVersion);
      if (problem) throw new BridgeError(problem);
      if (this.#state.source !== 'mock' && hello.capabilities.includes('claimHost') && !await this.#claim(generation)) return;
      this.#state.connection = 'connected';
      this.#state.capabilities = hello.capabilities;
      if (this.#state.source === 'mock') await this.#read('getMockChats', generation);
      else {
        if (this.#asksLists()) await this.#learnLists(generation);
        if (this.#disposed || generation !== this.#generation) return;
        if (this.#picksTab()) await this.#tellTab(this.#state.tab, generation);
        if (this.#disposed || generation !== this.#generation) return;
        this.#state.loading = false;
        this.#emit();
        this.#scheduleLive(0);
      }
    } catch (error) { this.#fail(error, generation); }
  }

  // A host that just lost its panel takes a few seconds to close its rooms, and a reopened panel simply waits for it.
  async #claim(generation) {
    for (let tries = 1; ; tries++) {
      try {
        await this.#bridge.request('claimHost');
        return !this.#disposed && generation === this.#generation;
      } catch (error) {
        if (error?.code !== 'HOST_BUSY' || tries >= HOST_BUSY_TRIES) throw error;
        await new Promise(resolve => this.#setTimer(resolve, HOST_BUSY_WAIT_MS));
        if (this.#disposed || generation !== this.#generation) return false;
      }
    }
  }

  #syncsFullList() { return this.#state.source === 'kakao-visible' && this.#state.capabilities.includes('getChatPage'); }
  #pageDue() { return this.#syncsFullList() && !this.#state.synced && !this.#syncHeld && this.#nextRow < this.#wanted; }

  // The list asks for the next rooms when the reader comes near its end (spec 7.20).
  loadMore() { this.#want(this.#nextRow + PAGE_ROOMS); }

  // A search, or a room whose window is open under a name others may share, needs the rest of the list.
  loadAll() { this.#want(Infinity); }

  #want(rows) {
    if (this.#disposed || !this.#syncsFullList() || this.#state.synced || rows <= this.#wanted) return;
    this.#wanted = rows;
    this.#state.paging = this.#pageDue();
    this.#emit();
    // A read under way schedules the next page itself when it ends.
    if (this.#liveTimer !== null && this.#pageDue()) this.#scheduleLive(0);
  }

  async #read(command, generation) {
    const offset = this.#pageDue() ? this.#nextRow : null;
    let delay = this.#liveInterval;
    try {
      const data = offset === null ? await this.#bridge.request(command)
        : await this.#bridge.request('getChatPage', { offset, limit: Math.min(MAX_PAGE_ROOMS, this.#wanted - offset) });
      if (this.#disposed || generation !== this.#generation || data.source !== this.#state.source) return;
      // Someone in KakaoTalk is looking at the other tab; the list waits until they leave it.
      if (typeof data.tab === 'string' && data.tab !== this.#state.tab) {
        if (!this.#disposed && generation === this.#generation) this.#scheduleLive(delay);
        return;
      }
      let chats = data.chats;
      const paged = offset !== null && data.nextRow > offset;
      if (paged) {
        chats = offset ? appendPage(this.#state.chats, data.chats) : mergeTop([], data.chats);
        this.#nextRow = data.nextRow;
      } else if (this.#syncsFullList()) chats = this.#withTopRows(data);
      if (offset !== null && data.nextRow >= data.rowCount) this.#state.synced = true;
      // Pages follow each other quickly while more are wanted. Once they stop, the top is read at once: the host scrolls
      // KakaoTalk's list back up before it reads the top, so the list is back where the user left it.
      if (paged) delay = this.#pageDue() ? PAGE_GAP_MS : 0;
      this.#slowRead = false;
      Object.assign(this.#state, { chats, selectedId: this.#selectionIn(chats), listOrigin: 'host', observedAt: data.observedAt, loading: false, error: null, rowCount: data.rowCount ?? null, paging: this.#pageDue() });
      this.#emit();
      // A read may have just brought KakaoTalk to its chats pane, and a list the host cannot name may be one list now.
      if (this.#asksLists() && (this.#state.lists === null || (this.#state.lists === 'split' && data.tab === null))) void this.#learnLists(generation);
    } catch (error) { this.#fail(error, generation); }
    if (!this.#disposed && generation === this.#generation) this.#scheduleLive(delay);
  }

  // A live read only shows the top of the list, so it reorders what the sync found instead of replacing it.
  // Rows from further down mean someone scrolled KakaoTalk; they say nothing about the order.
  #withTopRows(data) {
    const { chats } = this.#state;
    if (data.firstRow > 0 && chats.length) return chats;
    if (!this.#nextRow) return mergeTop([], data.chats);
    const merged = mergeTop(chats, data.chats);
    this.#nextRow += merged.length - chats.length;
    return merged;
  }

  // Visible ids follow row order, so a room that moves keeps its selection by title.
  #selectionIn(chats) {
    const selected = this.#state.chats.find(chat => chat.id === this.#state.selectedId);
    const same = selected && chats.find(chat => chat.title === selected.title && chat.isSelf === selected.isSelf);
    return same?.id ?? chats[0]?.id ?? null;
  }

  // Real-time sync: while connected to the visible list, re-read it on a fixed interval.
  // Live reads replace the list in place instead of clearing it first, so it never blinks.
  #scheduleLive(delay) {
    this.#stopLive();
    if (this.#disposed || !this.#active || this.#state.connection !== 'connected' || this.#state.source !== 'kakao-visible') return;
    const generation = this.#generation;
    this.#liveTimer = this.#setTimer(() => {
      this.#liveTimer = null;
      if (generation === this.#generation) void this.#read('getVisibleChats', generation);
    }, delay);
  }

  #stopLive() {
    if (this.#liveTimer === null) return;
    this.#clearTimer(this.#liveTimer);
    this.#liveTimer = null;
  }

  // The room view slows list reads while a room is open.
  setListInterval(ms) { this.#liveInterval = ms; }

  // An open room comes first: the host answers one request at a time, so the sync waits for the room to close.
  holdSync(held) {
    this.#syncHeld = Boolean(held);
    if (!held && this.#liveTimer !== null && this.#pageDue()) this.#scheduleLive(0);
  }

  setActive(active) {
    if (this.#disposed) return;
    this.#active = Boolean(active);
    const connected = this.#state.connection === 'connected';
    if (this.#active) {
      if (connected && this.#asksLists()) void this.#learnThenTell(this.#generation);
      else if (connected && this.#switchesTabs()) void this.#tellTab(this.#state.tab, this.#generation);
      this.#scheduleLive(0);
      return;
    }
    this.#stopLive();
    // Out of sight, KakaoTalk gets its own tab back; the host also puts its list back at the top.
    if (connected && this.#switchesTabs()) void this.#bridge.request('setChatTab', { tab: null }).catch(() => {});
    // A read of the top makes the host put KakaoTalk's list back where it was.
    else if (this.#pageDue() && this.#nextRow) void this.#bridge.request('getVisibleChats').catch(() => {});
  }

  #fail(error, generation) {
    if (this.#disposed || generation !== this.#generation || error?.code === 'CANCELLED') return;
    const connecting = this.#state.connection === 'connecting';
    const code = typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED';
    // KakaoTalk sometimes takes over a second to answer and the next read usually works, so only a second slow read
    // in a row is worth a warning. The live schedule tries again either way.
    if (code === 'AX_TIMEOUT' && this.#state.connection === 'connected' && this.#state.source === 'kakao-visible' && !this.#slowRead) {
      this.#slowRead = true;
      return;
    }
    // Rebuilding the full list takes a while; a read that fails says nothing about the rooms already found.
    if (!connecting && this.#syncsFullList() && this.#state.chats.length) {
      Object.assign(this.#state, { error: code, loading: false });
      this.#emit();
      return;
    }
    this.#clear();
    this.#state.error = code;
    if (connecting) {
      this.#state.connection = 'offline';
      this.#bridge.disconnect(this.#state.error);
    }
    this.#emit();
  }

  async refresh() {
    if (this.#disposed || this.#state.loading) return;
    const generation = ++this.#generation;
    this.#stopLive();
    this.#clear();
    if (this.#state.source === 'mock' && this.#state.connection !== 'connected') {
      Object.assign(this.#state, { chats: this.#sampleChats(this.#state.tab), selectedId: 'mock-1', listOrigin: 'offline' });
      this.#emit();
      return;
    }
    if (this.#state.connection !== 'connected') {
      this.#state.error = 'DISCONNECTED';
      this.#emit();
      return;
    }
    this.#state.loading = true;
    this.#emit();
    await this.#read(this.#state.source === 'mock' ? 'getMockChats' : 'getVisibleChats', generation);
  }

  // Something that is not a list read went wrong; the next good read clears it like any other.
  showError(code) {
    if (this.#disposed) return;
    this.#state.error = code;
    this.#emit();
  }

  select(id) {
    if (this.#disposed || !this.#state.chats.some(chat => chat.id === id)) return;
    this.#state.selectedId = id;
    this.#emit();
  }

  disconnect() {
    this.#generation++;
    this.#stopLive();
    this.#bridge.disconnect();
    this.#clear();
    this.#state.connection = 'offline';
    this.#state.capabilities = [];
    this.#emit();
  }

  dispose() {
    if (this.#disposed) return;
    this.disconnect();
    this.#disposed = true;
    this.#unsubscribe();
    this.#listeners.clear();
  }
}
