import { offlineMockChats } from './mock-data.mjs';

export class SidechatModel {
  #bridge;
  #listeners = new Set();
  #generation = 0;
  #disposed = false;
  #unsubscribe;
  #setTimer;
  #clearTimer;
  #liveInterval;
  #liveTimer = null;
  #active = true;
  #state = { source: 'mock', chats: offlineMockChats(), selectedId: 'mock-1', connection: 'offline', listOrigin: 'offline', observedAt: null, loading: false, error: null, capabilities: [] };

  constructor({ bridge, setTimer = (callback, delay) => globalThis.setTimeout(callback, delay), clearTimer = timer => globalThis.clearTimeout(timer), liveIntervalMs = 2000 }) {
    this.#bridge = bridge;
    this.#setTimer = (callback, delay) => setTimer(callback, delay);
    this.#clearTimer = timer => clearTimer(timer);
    this.#liveInterval = liveIntervalMs;
    this.#unsubscribe = bridge.onDisconnect(code => {
      this.#generation++;
      this.#stopLive();
      this.#clear();
      this.#state.connection = 'offline';
      this.#state.capabilities = [];
      this.#state.error = code;
      this.#emit();
    });
  }

  get state() { return { ...this.#state, chats: this.#state.chats.map(chat => ({ ...chat })), capabilities: [...this.#state.capabilities] }; }
  subscribe(listener) { this.#listeners.add(listener); return () => this.#listeners.delete(listener); }
  #emit() { if (!this.#disposed) for (const listener of this.#listeners) listener(this.state); }
  #clear() {
    Object.assign(this.#state, { chats: [], selectedId: null, observedAt: null, listOrigin: null, loading: false, error: null });
  }

  setSource(source) {
    if (this.#disposed || !['mock', 'kakao-visible'].includes(source) || source === this.#state.source) return;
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
    this.#clear();
    this.#state.connection = 'connecting';
    this.#state.loading = true;
    this.#emit();
    try {
      this.#bridge.connect();
      const hello = await this.#bridge.request('hello');
      if (this.#disposed || generation !== this.#generation) return;
      this.#state.connection = 'connected';
      this.#state.capabilities = hello.capabilities;
      if (this.#state.source === 'mock') await this.#read('getMockChats', generation);
      else {
        this.#state.loading = false;
        this.#emit();
        this.#scheduleLive(0);
      }
    } catch (error) { this.#fail(error, generation); }
  }

  async #read(command, generation) {
    try {
      const data = await this.#bridge.request(command);
      if (this.#disposed || generation !== this.#generation || data.source !== this.#state.source) return;
      Object.assign(this.#state, { chats: data.chats, selectedId: this.#selectionIn(data.chats), listOrigin: 'host', observedAt: data.observedAt, loading: false, error: null });
      this.#emit();
    } catch (error) { this.#fail(error, generation); }
    if (!this.#disposed && generation === this.#generation) this.#scheduleLive(this.#liveInterval);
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

  setActive(active) {
    if (this.#disposed) return;
    this.#active = Boolean(active);
    if (this.#active) this.#scheduleLive(0);
    else this.#stopLive();
  }

  #fail(error, generation) {
    if (this.#disposed || generation !== this.#generation || error?.code === 'CANCELLED') return;
    const connecting = this.#state.connection === 'connecting';
    this.#clear();
    this.#state.error = typeof error?.code === 'string' ? error.code : 'CONNECT_FAILED';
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
      Object.assign(this.#state, { chats: offlineMockChats(), selectedId: 'mock-1', listOrigin: 'offline' });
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
