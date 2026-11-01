import { BridgeError, HOST_NAME, MAX_PHOTO_REQUEST, MAX_SMALL_REQUEST, disconnectCode, requestTimeout, validateParams, validateResponse } from './protocol.mjs';

export { BridgeError, validateResponse };

export class NativeBridge {
  #connectNative;
  #consumeLastError;
  #setTimer;
  #clearTimer;
  #timeout;
  #port = null;
  #listeners = new Set();
  #pending = new Map();
  #cancelled = new Set();
  // The host answers one request at a time (link previews run beside it), so only the request it is working on
  // is timed; the rest wait in order. A cancelled request keeps its place until the host answers it.
  #queue = [];
  #queueTimer = null;
  // Link previews run beside the queue, two at a time like the host; the rest wait here untimed and unsent.
  #linksWaiting = [];
  #linksActive = new Set();
  #counter = 0;
  #messageListener;
  #disconnectListener;

  constructor({ connectNative, consumeLastError = () => {}, setTimer = (callback, delay) => globalThis.setTimeout(callback, delay), clearTimer = timer => globalThis.clearTimeout(timer), requestTimeoutMs = 5000 }) {
    this.#connectNative = connectNative;
    this.#consumeLastError = consumeLastError;
    // Browser timer APIs need their global receiver, never the bridge instance.
    this.#setTimer = (callback, delay) => setTimer(callback, delay);
    this.#clearTimer = timer => clearTimer(timer);
    this.#timeout = requestTimeoutMs;
  }

  connect() {
    if (this.#port) this.disconnect();
    let port;
    try {
      port = this.#connectNative(HOST_NAME);
      if (!port?.onMessage?.addListener || !port?.onDisconnect?.addListener || !port?.postMessage) throw new Error();
      this.#port = port;
      this.#messageListener = message => {
        if (this.#port !== port) return;
        if (message) { this.#dequeue(message.id); this.#finishLink(message.id); }
        if (message && this.#cancelled.has(message.id)) return;
        const pending = message && this.#pending.get(message.id);
        if (!pending) { this.disconnect('INVALID_RESPONSE'); return; }
        let response;
        try { response = validateResponse(message, pending.request); }
        catch { this.disconnect('INVALID_RESPONSE'); return; }
        this.#pending.delete(message.id);
        if (pending.timer !== null) this.#clearTimer(pending.timer);
        if (response.ok) pending.resolve(response.data);
        else pending.reject(new BridgeError(response.code));
      };
      this.#disconnectListener = () => {
        // Chrome requires lastError to be consumed; its contents never leave this adapter.
        const reason = this.#consumeLastError();
        if (this.#port === port) this.disconnect(disconnectCode(reason));
      };
      port.onMessage.addListener(this.#messageListener);
      port.onDisconnect.addListener(this.#disconnectListener);
    } catch {
      this.disconnect('CONNECT_FAILED');
      throw new BridgeError('CONNECT_FAILED');
    }
  }

  onDisconnect(listener) {
    this.#listeners.add(listener);
    return () => this.#listeners.delete(listener);
  }

  #timeQueueHead() {
    if (this.#queueTimer !== null || !this.#queue.length) return;
    this.#queueTimer = this.#setTimer(() => this.disconnect('TIMEOUT'), this.#queue[0].ms);
  }

  #dequeue(id) {
    const index = this.#queue.findIndex(entry => entry.id === id);
    if (index < 0) return;
    this.#queue.splice(index, 1);
    if (index > 0) return;
    if (this.#queueTimer !== null) this.#clearTimer(this.#queueTimer);
    this.#queueTimer = null;
    this.#timeQueueHead();
  }

  #post(request) {
    try { this.#port.postMessage(request); }
    catch { this.disconnect('CONNECT_FAILED'); }
  }

  #pumpLinks() {
    while (this.#port && this.#linksActive.size < 2 && this.#linksWaiting.length) {
      const id = this.#linksWaiting.shift();
      const pending = this.#pending.get(id);
      if (!pending) continue;
      pending.timer = this.#setTimer(() => this.disconnect('TIMEOUT'), requestTimeout('getLinkPreview', this.#timeout));
      this.#linksActive.add(id);
      this.#post(pending.request);
    }
  }

  #finishLink(id) {
    if (this.#linksActive.delete(id)) this.#pumpLinks();
  }

  #rejectPending(code, remember = false) {
    for (const [id, pending] of this.#pending) {
      if (pending.timer !== null) this.#clearTimer(pending.timer);
      if (remember) this.#cancelled.add(id);
      pending.reject(new BridgeError(code));
    }
    this.#pending.clear();
  }

  cancelPending() {
    this.#rejectPending('CANCELLED', true);
    if (this.#cancelled.size > 256) this.disconnect('REQUEST_LIMIT');
  }

  disconnect(code = 'DISCONNECTED') {
    const port = this.#port;
    this.#port = null;
    this.#rejectPending(code);
    this.#cancelled.clear();
    if (this.#queueTimer !== null) this.#clearTimer(this.#queueTimer);
    this.#queueTimer = null;
    this.#queue = [];
    this.#linksWaiting = [];
    this.#linksActive.clear();
    if (!port) return;
    port.onMessage.removeListener?.(this.#messageListener);
    port.onDisconnect.removeListener?.(this.#disconnectListener);
    try { port.disconnect(); } catch { /* Already closed. */ }
    for (const listener of this.#listeners) listener(code);
  }

  request(command, params) {
    try { validateParams(command, params); } catch (error) { return Promise.reject(error); }
    if (!this.#port) return Promise.reject(new BridgeError('DISCONNECTED'));
    if (this.#pending.size >= 32) return Promise.reject(new BridgeError('REQUEST_LIMIT'));
    const request = { version: 1, id: `sidechat-${this.#counter + 1}`, command };
    if (params !== undefined) request.params = params;
    const limit = command === 'stagePhoto' ? MAX_PHOTO_REQUEST : MAX_SMALL_REQUEST;
    if (new TextEncoder().encode(JSON.stringify(request)).length > limit) return Promise.reject(new BridgeError('REQUEST_TOO_LARGE'));
    this.#counter++;
    return new Promise((resolve, reject) => {
      this.#pending.set(request.id, { request, resolve, reject, timer: null });
      if (command === 'getLinkPreview') {
        this.#linksWaiting.push(request.id);
        this.#pumpLinks();
        return;
      }
      this.#queue.push({ id: request.id, ms: requestTimeout(command, this.#timeout) });
      this.#timeQueueHead();
      this.#post(request);
    });
  }
}
