export function portFixture() {
  const messages = new Set();
  const disconnects = new Set();
  return {
    sent: [], closed: false,
    onMessage: { addListener(listener) { messages.add(listener); }, removeListener(listener) { messages.delete(listener); } },
    onDisconnect: { addListener(listener) { disconnects.add(listener); }, removeListener(listener) { disconnects.delete(listener); } },
    postMessage(message) { this.sent.push(message); },
    disconnect() { this.closed = true; },
    receive(message) { for (const listener of messages) listener(message); },
    terminate() { for (const listener of disconnects) listener(); },
  };
}
