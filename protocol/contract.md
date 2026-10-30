# Sidechat native protocol v1

**Transport:** Chrome Native Messaging. Each message is a 4-byte little-endian length followed by UTF-8 JSON. Nothing is logged to stdout.

**Frame sizes (extension → host)**

| Request | Maximum |
|---|---|
| Any frame | 29,360,128 bytes |
| `stagePhoto` | 29,360,128 bytes |
| Every other command | 65,536 bytes; larger frames get `REQUEST_TOO_LARGE` |

**Response sizes (host → extension):** 1 MB overall (Chrome's limit), with these per-command caps:

| Response | Maximum |
|---|---|
| Lists and small replies | 65,536 bytes |
| `getRoomMessages` | 262,144 bytes |
| `getRoomImage` | 921,600 bytes |
| `getLinkPreview` | 460,800 bytes |

**Request:** `{ "version": 1, "id": "sidechat-1", "command": "...", "params": { ... } }`
- `id` matches `[A-Za-z0-9_-]{1,64}`.
- `params` is required for room commands and forbidden for `hello`, `getMockChats`, `getVisibleChats` and `openCaptureSettings`.
- Unknown keys, wrong types and out-of-range values return `REQUEST_INVALID`.
- Unknown commands return `COMMAND_UNSUPPORTED`. So do known commands this build has not implemented yet.
- No arbitrary script, selector, app ID or raw input is accepted.

| Command | params |
|---|---|
| `openRoom` | `{chatId (1–128), title (1–500)}` |
| `getRoomMessages` | `{roomToken, position: "bottom" \| "older"}` |
| `getRoomImage` | `{roomToken, imageId}` |
| `getRoomDate` | `{roomToken, itemId}` |
| `showInKakao` | `{roomToken, itemId}` |
| `getLinkPreview` | `{url}` (http or https, at most 2048 characters) |
| `sendMessage` | `{roomToken, text (1–10,000 code points), draftAtOpen (0–10,000), requestId}` |
| `stagePhoto` | `{roomToken, format: jpeg \| png \| heic \| gif \| webp, base64}` |
| `sendPhotos` | `{roomToken, stageIds (1–10, unique), requestId}` |
| `closeRoom` | `{roomToken, draft (0–10,000)}` |
| `openCaptureSettings` | none. Sent only when the user asks; the host asks macOS to list it under Screen Recording and opens that settings page. It never touches KakaoTalk. |

All IDs and tokens use the request ID pattern.

**Response format**
- Success: `{ "version": 1, "id": "...", "ok": true, "data": ... }`
- Error: `{ "version": 1, "id": "...", "ok": false, "error": { "code": "...", "message": "static text" } }`
- Malformed IDs come back as `null` and are never copied into errors.

**hello:** `{ "readOnly": boolean, "capabilities": [...] }`.
- The host lists only the commands it implements.
- The three base commands are always present.
- `readOnly` is true exactly when no write command (`openRoom`, `showInKakao`, `sendMessage`, `stagePhoto`, `sendPhotos`, `closeRoom`) is listed.

**List data:** `{ "source": "mock" | "kakao-visible", "chats": [...], "observedAt": "ISO8601", "partial": true }`.
- Chat: `{ "id", "title", "preview" | null, "time" | null, "unreadCount" | null, "isSelf" }`.
- Mock IDs are `mock-1`, `mock-2` and `mock-3`.
- Visible IDs follow row order and are valid for the session only.
- A missing unread count is `null`; it is never assumed to be read.

**Room data**

| Command | Data |
|---|---|
| `openRoom` | `{roomToken, title, members \| null, draft}` |
| `getRoomMessages` | `{messages ≤ 400, atStart, observedAt}` |
| `getRoomImage` | `{mime: "image/jpeg", base64, width, height}` |
| `getRoomDate` | `{text}` (the date read from a date-divider capture, 1–100 characters) |
| `showInKakao` | `{shown: true}` |
| `getLinkPreview` | `{url, title \| null, description \| null, siteName \| null, image \| null}` |
| `openCaptureSettings` | `{opened: true}` |
| `sendMessage` | `{status: "sent" \| "unconfirmed" \| "draftChanged", draft}`; `draft` is non-null only when the status is `draftChanged` |
| `stagePhoto` | `{stageId}` |
| `sendPhotos` | `{status: "sent" \| "unconfirmed"}` |
| `closeRoom` | `{closed: true}` |

Each message in `getRoomMessages` has these fields:
- `kind`: `text`, `photo`, `video`, `emoticon`, `file`, `system`, `date` or `unknown`
- `mine`, `sender`, `time`, `text`
- `unreadCount`, `imageId`, `itemId`, `width`, `height`
- `urls`: at most 20
- `images`: at most 20 entries of `{imageId, x, y, width, height}`. A photo bundle lists every image with its offset inside the bundle box; `width` and `height` are the box size.

`bottom` reads the last 30 rows of the room. `older` reads the 40 rows above the oldest row already delivered, plus 3 delivered rows so the two reads line up; it asks KakaoTalk for older rows only when fewer than 40 are loaded above. `atStart` is true once nothing older remains.

A `date` message has no text; its `itemId` can be passed to `getRoomDate`.

An `emoticon` message carries the text sent with the emoticon in `text`, or `null` if it was sent alone. The emoticon picture is never sent; `itemId` lets the extension ask KakaoTalk to show it.

**Room error codes:** `ROOM_CHANGED`, `ROOM_AMBIGUOUS`, `ROOM_UNAVAILABLE`, `ROOM_TOKEN_INVALID`, `CAPTURE_DENIED`, `CAPTURE_FAILED`, `IMAGE_UNAVAILABLE`, `LINK_BLOCKED`, `LINK_SKIPPED`, `LINK_FAILED`, `PHOTO_INVALID`, `PHOTO_TOO_LARGE`, `SEND_BUSY`, `FOCUS_GUARD`, `KAKAO_INPUT_FOCUSED`, `KAKAO_FULL_SCREEN`, `REQUEST_TOO_LARGE`. `KAKAO_FULL_SCREEN` (also for list reads) means the front window is full screen, which hides KakaoTalk's windows from accessibility; an open room is kept and works again once full screen ends.

**Rate limit:** at most 180 requests in any 60 seconds per host process. Going over returns `REQUEST_LIMIT` and the host exits. Every exit closes the room windows the host holds.

**Origin and host name:** the host checks the launching extension's origin and refuses other origins before processing anything. The origin is a build-time constant and is never taken from a request field. The host name is `com.sidechat.host`.
