import { BridgeError, MAX_PHOTO_REQUEST, MAX_SMALL_REQUEST, requestTimeout, validateParams, validateResponse } from './protocol.mjs';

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
      port = this.#connectNative('com.sidechat.host');
      if (!port?.onMessage?.addListener || !port?.onDisconnect?.addListener || !port?.postMessage) throw new Error();
      this.#port = port;
      this.#messageListener = message => {
        if (this.#port !== port) return;
        if (message && this.#cancelled.has(message.id)) return;
        const pending = message && this.#pending.get(message.id);
        if (!pending) { this.disconnect('INVALID_RESPONSE'); return; }
        let response;
        try { response = validateResponse(message, pending.request); }
        catch { this.disconnect('INVALID_RESPONSE'); return; }
        this.#pending.delete(message.id);
        this.#clearTimer(pending.timer);
        if (response.ok) pending.resolve(response.data);
        else pending.reject(new BridgeError(response.code));
      };
      this.#disconnectListener = () => {
        // Chrome requires lastError to be consumed; its contents never leave this adapter.
        this.#consumeLastError();
        if (this.#port === port) this.disconnect('DISCONNECTED');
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

  #rejectPending(code, remember = false) {
    for (const [id, pending] of this.#pending) {
      this.#clearTimer(pending.timer);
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
      const timer = this.#setTimer(() => this.disconnect('TIMEOUT'), requestTimeout(command, this.#timeout));
      this.#pending.set(request.id, { request, resolve, reject, timer });
      try { this.#port.postMessage(request); }
      catch { this.disconnect('CONNECT_FAILED'); }
    });
  }
}
