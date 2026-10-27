# Sidechat read-only protocol v1

Transport: Chrome Native Messaging, 4-byte little-endian byte length followed by UTF-8 JSON. Maximum frame size: 65536 bytes. No stdout logging.

Request: `{ "version": 1, "id": "request-1", "command": "hello" }`.
Only `hello`, `getMockChats`, `getVisibleChats` are accepted. Unknown keys, non-string or oversized IDs, unsupported versions and commands return a static error. No arbitrary script, URL, selector, app ID, click or text input is accepted.

Success: `{ "version": 1, "id": "request-1", "ok": true, "data": ... }`.
Error: `{ "version": 1, "id": "request-1", "ok": false, "error": { "code": "...", "message": "static text" } }`.
Malformed IDs are returned as `null`, never copied to errors.

hello data: `{ "readOnly": true, "capabilities": ["hello", "getMockChats", "getVisibleChats"] }`.
List data: `{ "source": "mock" | "kakao-visible", "chats": [...], "observedAt": "ISO8601", "partial": true }`.
Chat: `{ "id": "...", "title": "...", "preview": "..." | null, "time": "..." | null, "unreadCount": 0 | integer | null, "isSelf": boolean }`.
Mock IDs: `mock-1`, `mock-2`, `mock-3`. Real IDs are session-only, not message IDs. No conversation body is returned for real lists. Missing unread state is `null`, not assumed read. A real list selection stays in the extension and never opens the official app.

The host verifies the launching extension origin and refuses other origins before processing. Host name: `com.roomside.readonly`. Origin is generated during build and supplied to the host through a constant at build time; never accept a request field for it.
