import { offlineMockChats } from './mock-data.mjs';

export class RoomsideModel {
  #bridge;
  #listeners = new Set();
  #generation = 0;
  #disposed = false;
  #unsubscribe;
  #state = { source: 'mock', chats: offlineMockChats(), selectedId: 'mock-1', connection: 'offline', listOrigin: 'offline', observedAt: null, loading: false, error: null };

  constructor({ bridge }) {
    this.#bridge = bridge;
    this.#unsubscribe = bridge.onDisconnect(code => {
      this.#generation++;
      this.#clear();
      this.#state.connection = 'offline';
      this.#state.error = code;
      this.#emit();
    });
  }

  get state() { return { ...this.#state, chats: this.#state.chats.map(chat => ({ ...chat })) }; }
  subscribe(listener) { this.#listeners.add(listener); return () => this.#listeners.delete(listener); }
  #emit() { if (!this.#disposed) for (const listener of this.#listeners) listener(this.state); }
  #clear() {
    Object.assign(this.#state, { chats: [], selectedId: null, observedAt: null, listOrigin: null, loading: false, error: null });
  }

  setSource(source) {
    if (this.#disposed || !['mock', 'kakao-visible'].includes(source) || source === this.#state.source) return;
    this.#generation++;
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
      await this.#bridge.request('hello');
      if (this.#disposed || generation !== this.#generation) return;
      this.#state.connection = 'connected';
      if (this.#state.source === 'mock') await this.#read('getMockChats', generation);
      else { this.#state.loading = false; this.#emit(); }
    } catch (error) { this.#fail(error, generation); }
  }

  async #read(command, generation) {
    try {
      const data = await this.#bridge.request(command);
      if (this.#disposed || generation !== this.#generation || data.source !== this.#state.source) return;
      Object.assign(this.#state, { chats: data.chats, selectedId: data.chats[0]?.id ?? null, listOrigin: 'host', observedAt: data.observedAt, loading: false, error: null });
      this.#emit();
    } catch (error) { this.#fail(error, generation); }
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
    // getVisibleChats is reachable only through an explicit refresh action.
    await this.#read(this.#state.source === 'mock' ? 'getMockChats' : 'getVisibleChats', generation);
  }

  select(id) {
    if (this.#disposed || !this.#state.chats.some(chat => chat.id === id)) return;
    this.#state.selectedId = id;
    this.#emit();
  }

  disconnect() {
    this.#generation++;
    this.#bridge.disconnect();
    this.#clear();
    this.#state.connection = 'offline';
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
