const COMMANDS = new Set(['hello', 'getMockChats', 'getVisibleChats']);
const REQUEST_ID = /^[A-Za-z0-9_-]{1,64}$/;
const MOCK_IDS = new Set(['mock-1', 'mock-2', 'mock-3']);

export class BridgeError extends Error {
  constructor(code) {
    super(code);
    this.name = 'BridgeError';
    this.code = code;
  }
}

function objectWithKeys(value, keys) {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    && Object.keys(value).length === keys.length && keys.every(key => Object.hasOwn(value, key));
}

function boundedText(value, maximum, nullable = false) {
  return (nullable && value === null) || (typeof value === 'string' && value.length <= maximum);
}

function invalid() {
  throw new BridgeError('INVALID_RESPONSE');
}

export function validateResponse(message, request) {
  if (!COMMANDS.has(request.command)) throw new BridgeError('UNSUPPORTED_COMMAND');
  if (!REQUEST_ID.test(request.id) || !message || message.version !== 1 || message.id !== request.id || typeof message.ok !== 'boolean') invalid();
  let size;
  try { size = new TextEncoder().encode(JSON.stringify(message)).length; } catch { invalid(); }
  if (size > 65536) invalid();
  if (!message.ok) {
    if (!objectWithKeys(message, ['version', 'id', 'ok', 'error'])
      || !objectWithKeys(message.error, ['code', 'message'])
      || typeof message.error.code !== 'string' || !/^[A-Z_]{1,64}$/.test(message.error.code)
      || !boundedText(message.error.message, 500)) invalid();
    return { ok: false, code: message.error.code };
  }
  if (!objectWithKeys(message, ['version', 'id', 'ok', 'data'])) invalid();
  const data = message.data;
  if (request.command === 'hello') {
    if (!objectWithKeys(data, ['readOnly', 'capabilities']) || data.readOnly !== true
      || !Array.isArray(data.capabilities) || data.capabilities.length !== COMMANDS.size
      || new Set(data.capabilities).size !== COMMANDS.size || !data.capabilities.every(command => COMMANDS.has(command))) invalid();
    return { ok: true, data: { readOnly: true, capabilities: [...data.capabilities] } };
  }
  const source = request.command === 'getMockChats' ? 'mock' : 'kakao-visible';
  if (!objectWithKeys(data, ['source', 'chats', 'observedAt', 'partial']) || data.source !== source
    || data.partial !== true || !Array.isArray(data.chats) || data.chats.length > 100
    || typeof data.observedAt !== 'string'
    || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|[+-]\d{2}:\d{2})$/.test(data.observedAt)
    || !Number.isFinite(Date.parse(data.observedAt))) invalid();
  const ids = new Set();
  const chats = data.chats.map(chat => {
    if (!objectWithKeys(chat, ['id', 'title', 'preview', 'time', 'unreadCount', 'isSelf'])
      || !boundedText(chat.id, 128) || !chat.id.length || ids.has(chat.id)
      || (source === 'mock' && !MOCK_IDS.has(chat.id))
      || !boundedText(chat.title, 500) || !boundedText(chat.preview, 4000, true)
      || !boundedText(chat.time, 100, true) || typeof chat.isSelf !== 'boolean'
      || !(chat.unreadCount === null || (Number.isSafeInteger(chat.unreadCount) && chat.unreadCount >= 0))) invalid();
    ids.add(chat.id);
    return { id: chat.id, title: chat.title, preview: chat.preview, time: chat.time, unreadCount: chat.unreadCount, isSelf: chat.isSelf };
  });
  return { ok: true, data: { source, chats, observedAt: data.observedAt, partial: true } };
}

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
      port = this.#connectNative('com.roomside.readonly');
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

  request(command) {
    if (!COMMANDS.has(command)) return Promise.reject(new BridgeError('UNSUPPORTED_COMMAND'));
    if (!this.#port) return Promise.reject(new BridgeError('DISCONNECTED'));
    if (this.#pending.size >= 32) return Promise.reject(new BridgeError('REQUEST_LIMIT'));
    const request = { version: 1, id: `roomside-${++this.#counter}`, command };
    return new Promise((resolve, reject) => {
      const timer = this.#setTimer(() => this.disconnect('TIMEOUT'), this.#timeout);
      this.#pending.set(request.id, { request, resolve, reject, timer });
      try { this.#port.postMessage(request); }
      catch { this.disconnect('CONNECT_FAILED'); }
    });
  }
}
