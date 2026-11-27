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
| `getWallpaper` | 262,144 bytes |

**Request:** `{ "version": 1, "id": "sidechat-1", "command": "...", "params": { ... } }`
- `id` matches `[A-Za-z0-9_-]{1,64}`.
- `params` is required for `getChatPage`, room commands, `setUsage` and `setChatTab`, and forbidden for `hello`, `getMockChats`, `getVisibleChats`, `openCaptureSettings`, `openAccessibilitySettings`, `getDiagnostics`, `getWallpaper`, `claimHost` and `getChatLists`.
- Unknown keys, wrong types and out-of-range values return `REQUEST_INVALID`.
- Unknown commands return `COMMAND_UNSUPPORTED`. So do known commands this build has not implemented yet.
- No arbitrary script, selector, app ID or raw input is accepted.

| Command | params |
|---|---|
| `getChatPage` | `{offset (≥ 0), limit (1–20)}` |
| `openRoom` | `{chatId (1–128), title (1–500), preview (≤ 4,000) \| null, time (≤ 100) \| null, titleRows (≥ 1) \| null}` |
| `getRoomMessages` | `{roomToken, position: "bottom" \| "older"}` |
| `getRoomImage` | `{roomToken, imageId}` |
| `getRoomDate` | `{roomToken, itemId}` |
| `getRoomReply` | `{roomToken, itemId}` (a message's `replyId`; from 0.1.13) |
| `showInKakao` | `{roomToken, itemId}` |
| `getLinkPreview` | `{url}` (http or https, at most 2048 characters) |
| `sendMessage` | `{roomToken, text (1–10,000 code points), draftAtOpen (0–10,000), requestId}` |
| `stagePhoto` | `{roomToken, format: jpeg \| png \| heic \| gif \| webp, base64}` |
| `setUsage` | `{consent?: boolean, theme?: "glass" \| "terminal"}`; `{}` only reads |
| `setChatTab` | `{tab: "chats" \| "openChats" \| null}`; `null` lets go of KakaoTalk's list |
| `getChatLists` | none |
| `sendPhotos` | `{roomToken, stageIds (1–10, unique), requestId}` |
| `closeRoom` | `{roomToken, draft (0–10,000)}` |
| `openCaptureSettings` | none. Sent only when the user asks; the host asks macOS to list it under Screen Recording and opens that settings page. It never touches KakaoTalk. |
| `openAccessibilitySettings` | none. Sent only when the user presses the panel's button; the host shows the system request that lists it under Accessibility. It never touches KakaoTalk. |
| `getDiagnostics` | none. Sent only when the user presses `진단 복사`. Reads versions, permissions and window counts, and works without the lock. |
| `getWallpaper` | none. Never touches KakaoTalk. |

All IDs and tokens use the request ID pattern.

**Response format**
- Success: `{ "version": 1, "id": "...", "ok": true, "data": ... }`
- Error: `{ "version": 1, "id": "...", "ok": false, "error": { "code": "...", "message": "static text" } }`
- Malformed IDs come back as `null` and are never copied into errors.

**hello:** `{ "readOnly": boolean, "capabilities": [...], "hostVersion": string, "minExtensionVersion": string }`.
- The host lists only the commands it implements.
- The three base commands are always present.
- `readOnly` is true exactly when no write command (`getChatPage`, `openRoom`, `showInKakao`, `sendMessage`, `stagePhoto`, `sendPhotos`, `closeRoom`, `setChatTab`) is listed.

**List data:** `{ "source": "mock" | "kakao-visible", "chats": [...], "observedAt": "ISO8601", "partial": true, "firstRow": 0, "rowCount": 1976 }`.
- `firstRow` is the place of the first row read in KakaoTalk's whole list and `rowCount` is the size of that list. Above 0 in a live read, someone has scrolled KakaoTalk's list.
- Chat: `{ "id", "title", "preview" | null, "time" | null, "unreadCount" | null, "isSelf" }`.
- Mock IDs are `mock-1`, `mock-2` and `mock-3`.
- Visible IDs end with the row's place in the list and are valid for the session only. The extension renumbers them as rooms move; the host treats the number as where to start looking.
- A missing unread count is `null`; it is never assumed to be read.
- After the extension has sent `setChatTab` with a list, `getVisibleChats` and `getChatPage` data also carry `tab`: `"chats"`, `"openChats"`, or `null` when the host cannot tell. Without `setChatTab` the key is absent.

**Chat tabs (spec 7.15):** KakaoTalk's list window shows `채팅` or `오픈채팅`, chosen with two buttons above the list. `setChatTab` sets the list the panel wants and returns `{tab}`, the list showing afterwards (`null` when the host cannot tell). The two buttons look the same whichever list shows, so the host learns it by pressing: it presses the wanted list's button and watches for 0.8 s; a change in the list (rows, place in the window, number of scroll areas) means the other list was showing, no change means this one already was. It remembers each list's place in the window (the chats list sits lower, under a folder bar) and tells the lists apart by it afterwards. It presses only when exactly one button of each name is there, never while KakaoTalk is frontmost, and puts the list back at its top first. Before every `getVisibleChats`, `getChatPage` and `openRoom` it switches again if the user changed the list and has left KakaoTalk. `{tab: null}`, the end of the connection and the host's exit put the user's own list back, but only if the list is still the one the host chose and KakaoTalk is not frontmost. A press that brings KakaoTalk forward is `FOCUS_GUARD`.

**One chat list (spec 7.17):** KakaoTalk can keep open chats in the chat list instead of a list of their own (a user setting). The chats pane then has no `채팅` / `오픈채팅` buttons; a `채팅` text heads the one list. The list check takes either heading, exactly one. `getChatLists` returns `{lists: "split" | "single" | null}`, the chats pane's shape without pressing anything (`null` off the chats pane or when the shape cannot be told). With one list the host presses no list button, `setChatTab` returns `{tab: null}`, reads carry `tab: null`, and letting go puts back only the pane. A list button that cannot be pressed no longer stops a read: the read goes on with the list showing (`setChatTab` itself still reports it). The extension asks `getChatLists` after connecting and when the panel shows again, and after reads while the shape is unknown or a split list's read carries `tab: null`; with one list it hides its toggle and sends no list pick.

**KakaoTalk panes (spec 7.16):** the list window shows one of three panes, picked with side bar buttons whose identifiers are `friends`, `chatrooms` and `more`. They look the same whichever pane shows, so the host tells the pane by its contents: the `채팅` and `오픈채팅` buttons (chats pane), a `친구` heading (friends) or a `더보기` heading (more). Before every `getVisibleChats`, `getChatPage` and `openRoom`, and when `setChatTab` picks a list, a friends or more pane is switched to the chats pane by pressing `chatrooms`, whether or not the panel sent `setChatTab`. The press's result code is not trusted (a busy KakaoTalk reports a failed press that still switched); the host watches for the chats pane for 1.5 s. While KakaoTalk is frontmost it does not press and reads fail with `KAKAO_OTHER_PANE`, as they do when the pane does not change in time (`setChatTab` itself does not fail for this). Without exactly one button of each identifier, or when the pane cannot be told (a locked or logged-out KakaoTalk), nothing is pressed and reads fail as before with `LIST_UNAVAILABLE`. `{tab: null}`, the end of the connection and the host's exit put back the pane from before the host first switched, after the list, but only if the chats pane still shows and KakaoTalk is not frontmost.

**Chat pages:** `getChatPage` scrolls KakaoTalk's list with its scroll bar and reads rows `offset` to `offset + limit`. Its data is list data plus `nextRow`, the row the next page starts from.
- A row that cannot be parsed is skipped and `nextRow` moves past it. An oversized page is shortened and `nextRow` points at the first room left out.
- While KakaoTalk is frontmost the list is not scrolled: the reply shows the rows on screen and `nextRow` equals `offset`.
- The next `getVisibleChats`, `openRoom` and the host's exit put a scrolled list back at its top.

**Opening a room:** the host looks at the row in `chatId`, then the top of the list, then the screens around that row, for the row with the same `title`, `preview` and `time`. If none has all three, one row with the name is opened (a new message changes the preview); more than one is `ROOM_AMBIGUOUS` and none is `ROOM_CHANGED`.

**Which window is the room:** `titleRows` is how many rows of the whole list carry `title`, or `null` until the whole list has been read. A window already open with that title is used only when `titleRows` is 1; 2 or more is `ROOM_AMBIGUOUS`, `null` is `ROOM_LIST_PENDING`. A newly opened window whose title is not `title` is closed and reported as `ROOM_MISMATCH`, and `sendMessage` and `sendPhotos` check the title again first and return `ROOM_MISMATCH` without touching the input. Titles compare after trimming spaces and composing Hangul.

**Room data**

| Command | Data |
|---|---|
| `openRoom` | `{roomToken, title, members \| null, draft}` |
| `getRoomMessages` | `{messages ≤ 400, atStart, observedAt}` |
| `getRoomImage` | `{mime: "image/jpeg", base64, width, height}` |
| `getRoomDate` | `{text}` (the date read from a date-divider capture, 1–100 characters) |
| `getRoomReply` | `{to, quote}`: whom a reply answers (≤ 200 characters) and what it quotes (≤ 300), read from the top of its bubble; either may be `null`, not both |
| `showInKakao` | `{shown: true}` |
| `getLinkPreview` | `{url, title \| null, description \| null, siteName \| null, image \| null}` |
| `openCaptureSettings` | `{opened: true}` |
| `openAccessibilitySettings` | `{opened: true}` |
| `getDiagnostics` | `{hostVersion, macOS, kakaoVersion \| null, kakaoPane, kakaoLists, listShape, trusted, captureAllowed, publicWindows, serverWindows}`. `kakaoPane` (from 0.1.5; older hosts leave it out) is `chatrooms`, `friends`, `more`, `unknown` or `null` when the window cannot be read. `kakaoLists` and `listShape` (from 0.1.6) are the chats pane's shape (`split`, `single` or `null`) and where the list check stops: `ok`, `window`, `sidebar`, `heading`, `tables`, `path`, `container`, `structure`, or `null` when the window cannot be read. Never a title, a name or a message. |
| `getWallpaper` | `{mime: "image/jpeg", base64, width, height}` (the current desktop picture, at most 480 px on its long side) |
| `sendMessage` | `{status: "sent" \| "unconfirmed" \| "draftChanged", draft}`; `draft` is non-null only when the status is `draftChanged` |
| `stagePhoto` | `{stageId}` |
| `sendPhotos` | `{status: "sent" \| "unconfirmed"}` |
| `closeRoom` | `{closed: true}` |
| `setUsage` | `{consent: boolean \| null, installId \| null}` |

**Usage (spec 7.10):** `setUsage` needs no lock and touches only `~/Library/Application Support/Sidechat/usage.json`. The first `consent: true` makes a random install ID; `consent: false` drops the stored numbers and keeps the ID. While consent is true the host counts `claimHost` (panel), `openRoom` (room) and sent or unconfirmed `sendMessage` (1) and `sendPhotos` (photos), and keeps the reported theme for the day. After `claimHost` it posts each finished day once to the build's receiver as `{installId, date, appVersion, panelOpens, roomOpens, messagesSent, theme}` and removes a day only when the receiver answers `{"ok": true}`. Days run from midnight to midnight in Korea (Asia/Seoul) whatever the Mac's time zone; the receiver stores its own time of receipt as KST text. Nothing from a conversation is stored or sent. From 0.1.7 the panel sends only `theme` (and reads the install ID for diagnostics); consent is changed in the installer app's `사용량 설정…` menu, which writes the same file.

Each message in `getRoomMessages` has these fields:
- `kind`: `text`, `photo`, `video`, `emoticon`, `file`, `system`, `date` or `unknown`. KakaoTalk's read marker comes as `system` with the text `여기까지 읽었습니다` (from 0.1.12). From 0.1.13 every KakaoTalk notice (someone joined or left, a channel's notice above its card) is a `system` line.
- `mine`, `sender`, `time`, `text`. `sender` comes only from a profile row inside the rows read, so the first messages of a read that starts inside someone's run carry `null`; the panel treats a missing sender like a missing time when it lines reads up, and fills it from the message above.
- `unreadCount`, `imageId`, `itemId`, `width`, `height`. A `text` whose text ends with `…` or `...` (KakaoTalk shortens long texts that way) carries an `itemId` for `showInKakao`.
- `urls`: at most 20
- `replyId` (from 0.1.13): for a reply, the id to pass to `getRoomReply`; otherwise `null`. KakaoTalk draws whom a reply answers and what it quotes inside the bubble only.
- `buttons` (from 0.1.13): `true` for a channel card's text, whose buttons KakaoTalk does not expose; its `itemId` brings the card's buttons into view with `showInKakao`. A card's image comes as the `photo` before it, when the card is wholly inside the window. Hosts before 0.1.13 send neither key; 0.1.13 sends both on every message.
- `images`: at most 20 entries of `{imageId, x, y, width, height}`. A photo bundle lists every image with its offset inside the bundle box; `width` and `height` are the box size.

`bottom` reads the last 30 rows of the room. `older` reads the 40 rows above the oldest row already delivered, plus 3 delivered rows so the two reads line up; it asks KakaoTalk for older rows only when fewer than 40 are loaded above. `atStart` is true once nothing older remains.

A `date` message has no text; its `itemId` can be passed to `getRoomDate`.

An `emoticon` message carries the text sent with the emoticon in `text`, or `null` if it was sent alone. The emoticon picture is never sent; `itemId` lets the extension ask KakaoTalk to show it.

**Room error codes:** `ROOM_CHANGED`, `ROOM_AMBIGUOUS`, `ROOM_LIST_PENDING`, `ROOM_MISMATCH`, `ROOM_UNAVAILABLE`, `ROOM_TOKEN_INVALID`, `CAPTURE_DENIED`, `CAPTURE_FAILED`, `CAPTURE_NO_WINDOW`, `CAPTURE_TIMEOUT`, `CAPTURE_OFF_SCREEN`, `CAPTURE_MINIMIZED`, `CAPTURE_HIDDEN`, `IMAGE_UNAVAILABLE`, `LINK_BLOCKED`, `LINK_SKIPPED`, `LINK_FAILED`, `PHOTO_INVALID`, `PHOTO_TOO_LARGE`, `SEND_BUSY`, `FOCUS_GUARD`, `KAKAO_IN_USE`, `KAKAO_INPUT_FOCUSED`, `KAKAO_FULL_SCREEN`, `REQUEST_TOO_LARGE`. `KAKAO_FULL_SCREEN` (also for list reads) means KakaoTalk's list window could not be found on any Space while the front window is full screen. `WALLPAPER_UNAVAILABLE` means the desktop picture could not be read; the panel keeps what it has. `KAKAO_IN_USE` means a capture would have to scroll a window while KakaoTalk is in front; the panel tries again later. Captures name where they failed: `CAPTURE_NO_WINDOW` (the room window is not among the windows ScreenCaptureKit lists; the host looks for it by its window number first, then by owner and frame), `CAPTURE_TIMEOUT` (no picture within 3 s), `CAPTURE_OFF_SCREEN` (the element is not wholly inside the room's view after scrolling), `CAPTURE_MINIMIZED`, `CAPTURE_HIDDEN` (the window is not drawn on any screen now, so the picture came out empty; it is never sent); anything else is `CAPTURE_FAILED`. A capture uses the scale of the display the window is on.

**One host at a time:** the first command that touches KakaoTalk takes `~/Library/Application Support/Sidechat/host.lock`. A host that cannot take it answers those commands with `HOST_BUSY` and leaves KakaoTalk alone when it exits; `hello`, `getMockChats`, `getLinkPreview`, `openCaptureSettings` and `getWallpaper` work without it. `claimHost` takes the lock and does nothing else, returning `{ "claimed": true }`. After `hello` the extension asks for it once a second, up to eight times, because the host of a just-closed panel can take a few seconds to finish; after that it ends the connection and shows `HOST_BUSY`. The lock ends with the process and the file holds nothing.

**Rate limit:** at most 600 requests in any 60 seconds per host process. Going over returns `REQUEST_LIMIT` and the host exits. Every exit closes the room windows the host holds, puts the chat list back at its top and gives KakaoTalk its own list tab back.

**Origin and host name:** the host checks the launching extension's origin against a build-time list and refuses other origins before processing anything. An origin is never taken from a request field. The host name is `com.sidechat.host`.

**Versions:** `hello` carries `hostVersion` and `minExtensionVersion` as `major.minor.patch`, compared part by part as numbers. The extension ends the connection with `HOST_UPDATE_NEEDED` if `hostVersion` is below its own minimum, or `EXTENSION_UPDATE_NEEDED` if its version is below `minExtensionVersion`. A `hello` without these keys counts as `0.0.0`. Hosts from 0.1.13 ask for at least extension 0.1.13, because older extensions refuse messages with `replyId` and `buttons`. The extension ignores keys and commands it does not know.
