# Sidechat 채팅방 기능 구현 계획

> **에이전트 작업자용:** 이 계획은 작업 단위로 실행한다. 필수 하위 스킬은 superpowers:subagent-driven-development(추천) 또는 superpowers:executing-plans이다. 진행 상황은 체크박스(`- [ ]`)로 표시한다.

**목표:** 승인된 사양대로 Sidechat에서 다음을 할 수 있게 한다. 이 모든 동작에서 카카오톡을 앞으로 가져오지 않는다.

- 카카오톡 방을 열고 읽는다.
- 사진과 링크 미리보기를 본다.
- 텍스트와 사진을 보낸다.

**구조:**

- **확장:** 화면, 모델, 메신저 어댑터를 둔다. Native Messaging 명령을 늘려 Swift 보조 앱과 이어진다.
- **보조 앱:** 접근성 읽기·동작, ScreenCaptureKit 캡처, 링크 미리보기 가져오기를 맡는다.
- **로직 분리:**
  - 판단 로직(해석, 병합, 자르기, 주소 검사)은 순수 함수로 두고 합성 데이터로 검사한다.
  - OS 호출 층은 얇게 둔다.

**기술:**

- 확장: Manifest V3 ES 모듈. 외부 의존성 없이 `node:test`로 검사한다.
- 보조 앱: `swiftc`, AppKit, ApplicationServices, ScreenCaptureKit, Foundation `URLSession`.
- Python `unittest`.

**사양:** [room-access-spec.ko.md](room-access-spec.ko.md) (개정 4, 2026-10-30 승인)

## 전체 제약 (사양의 값 그대로)

모든 작업에 적용된다.

**기준과 이름**

- **기준 버전:** 카카오톡 26.9.0, Aside 1.0.1022.1. 구조가 다르면 아무것도 조작하지 않고 오류로 멈춘다.
- **의존성:** 외부 npm 의존성은 없다. Swift는 시스템 프레임워크만 쓴다.
- **이름:**

  | 대상 | 이름 |
  |---|---|
  | 호스트 이름 | `com.sidechat.host` |
  | 보조 앱 | `SidechatHost.app` |
  | 번들 ID | `com.sidechat.host` |
  | 모델 | `SidechatModel` |
  | 요청 ID | `sidechat-N` |
  | 아이콘 | `icons/sidechat-{16,32,48,128}.png` |

  확장 ID `laoedijibnkgoonhaalkmpgleabchfmh`는 유지한다.

**카카오톡 조작**

- **활성화 금지:** 카카오톡을 활성화하거나 창을 올리는 호출은 `ShowInKakao.swift` 한 파일에만 둔다(`showInKakao` 명령).
- **갱신 간격:** 목록은 2초마다, 방이 열려 있는 동안은 5초마다 읽는다. 방은 2초마다 읽는다. 패널이 안 보이면 멈춘다.
- **요청 속도 상한:** 1분 180회.

**크기 상한**

| 대상 | 상한 |
|---|---|
| 요청 | 64KB. `stagePhoto`만 28MB |
| 응답: 목록 | 64KB |
| 응답: 방 메시지 | 256KB **(내 판단)** |
| 응답: 이미지 | 900KB |
| 응답: 링크 미리보기 | 450KB **(내 판단: 300KB 이미지의 base64 포함)** |

**보내기**

- 텍스트는 10,000자까지다.
- 사진은 JPEG, PNG, HEIC, GIF, WebP만 받는다. 한 번에 최대 10장, 한 장에 최대 20MB다.
- 확인은 5초 안에 한다.
- 자동으로 다시 보내지 않고, 한 번에 하나씩 보낸다.

**표시**

- 사진 폭은 최대 240px이다. 캡처 JPEG 품질은 0.8에서 시작한다.
- 채팅방 배경 없이 사진 영역만 잘라 보여 준다.
- 썸네일과 프로필 사진은 없다.

**링크 미리보기**

- `http`와 `https`만 허용한다.
- 리디렉션은 최대 5회다.
- 시간은 5초, HTML은 1MB까지다. 이미지는 원본 5MB까지 받아 300KB 이하로 줄인다.
- 동시에 2개까지 가져온다.
- 쿠키, 저장된 로그인, 캐시를 쓰지 않는다.
- 사설망, 루프백, 링크 로컬, 멀티캐스트 주소는 막는다.
- `token`, `code`, `signature`, `unsubscribe`가 들어간 링크는 건너뛴다.

**데이터와 검증**

- **데이터:** 메모리에만 둔다. 디스크, 로그, 분석, AI 호출은 없다. 네트워크는 링크 미리보기만 쓴다.
- **검증 시기:**
  - 개발 중에는 AGENTS.md의 개발 중 규칙을 따른다.
  - 출시 전 실제 테스트는 사용자가 그때 허용한 방, 동작, 출력 범위 안에서만 한다.

## 검토 초점

어떤 작업의 테스트에도 잡히지 않을 수 있지만 사용자에게 가장 먼저 문제가 될 다섯 가지다. 각 항목의 테스트는 해당 작업에 넣었다.

1. **같은 이름의 방이 둘 이상인 경우:** 동명이인과의 1:1 방 등이다. 열거나 보내지 않고 `ROOM_AMBIGUOUS`로 멈춘다. → 작업 7
2. **보내는 중에 다른 방으로 옮기거나 뒤로 가는 경우:** 전송은 처음 방 토큰으로만 가고, 결과도 그 방에만 반영된다. 새 방의 입력창은 건드리지 않는다. → 작업 10
3. **한글 입력을 조합하는 중에 Enter를 누르는 경우:** 보내지 않는다. Shift+Enter는 줄바꿈이다. 끝의 공백과 줄바꿈을 정규화한 뒤 전송을 확인한다. → 작업 9, 11
4. **방을 쓰는 중에 카카오톡이 종료되거나 사용자가 방 창을 닫는 경우:** `ROOM_UNAVAILABLE`로 갱신을 멈추고 보내기를 막는다. → 작업 7, 10
5. **사진을 붙여 넣다가 실패하는 경우:** 예를 들어 전송 확인 창이 뜨지 않을 때다. 클립보드를 원래대로 돌려놓고 다시 시도하지 않는다. → 작업 9

## 진행 관문

- **G0 (작업 1 뒤):** 구조 조사 결과를 사양 "확인" 항목에 반영하고 사용자 확인을 받는다. 작업 7~9의 해석 규칙, 테스트 데이터, 동작 방법은 여기서 확정한다. 카카오톡을 앞으로 가져오지 않고 방을 열 수 없으면 멈추고 보고한다.
- **G1 (작업 2 뒤):** 이 Mac에 새 호스트 이름을 등록하는 것은 실행 직전에 사용자 확인을 받는다. 실제 기기 확인은 이 브랜치를 메인 체크아웃에 합친 뒤 한다. 합칠지는 사용자가 정한다.
- **G2 (작업 12):** 실제 기기 확인은 출시 전 실제 테스트 규칙을 따른다. 사용자가 허용한 범위 안에서만 한다.

## 파일 구조

| 파일 | 역할 |
|---|---|
| `extension/src/protocol.mjs` (새) | 명령 목록, 명령별 요청 매개변수 검사, 응답 검사, 크기 상한 |
| `extension/src/bridge.mjs` | 연결, 요청과 응답 대응. `request(command, params)` |
| `extension/src/model.mjs` | `SidechatModel`: 목록, 연결, 실시간 목록 갱신 |
| `extension/src/thread-merge.mjs` (새) | 방 메시지 병합(순수 함수) |
| `extension/src/kakao-adapter.mjs` (새) | 메신저 어댑터의 카카오톡 구현(명령 호출만 한다) |
| `extension/src/room-model.mjs` (새) | 방 상태: 열기, 갱신, 지난 메시지, 작성 중인 글, 보내기, 첨부, 이미지, 링크 |
| `extension/src/mock-room.mjs` (새) | 미리보기용 합성 어댑터 |
| `extension/src/compose.mjs` (새) | 입력창 순수 도우미: Enter 판정, 링크 분리, 첨부 검사 |
| `extension/src/view-list.mjs`, `view-room.mjs` (새) | 화면 그리기 |
| `extension/sidepanel.html`, `src/sidepanel.css`, `src/sidepanel.mjs` | 시안 v4를 적용한 사이드바 화면과 연결부 |
| `host/Sources/Protocol.swift` | 요청 매개변수, 명령별 상한, 오류 코드, 속도 상한 |
| `host/Sources/main.swift` | 명령 분기 |
| `host/Sources/KakaoApp.swift` (새) | 카카오톡 프로세스와 창 찾기, 공통 접근성 읽기 도우미. 목록 창은 주 창이 아니라 창 목록에서 찾는다. |
| `host/Sources/VisibleReader.swift` | `KakaoApp`을 쓰도록 정리 |
| `host/Sources/RoomParser.swift` (새) | 방 창 트리를 메시지로 바꾸는 순수 해석기 |
| `host/Sources/RoomSession.swift` (새) | 방 토큰과 창 대응, 열기, 닫기, 스크롤, 읽기, 작성 중인 글, 포커스 지킴이 |
| `host/Sources/ImageCrop.swift` (새) | 자를 영역 계산과 JPEG 인코딩(순수 함수) |
| `host/Sources/Capture.swift` (새) | ScreenCaptureKit 창 캡처 |
| `host/Sources/ShowInKakao.swift` (새) | 유일하게 카카오톡을 앞으로 가져오는 파일 |
| `host/Sources/LinkPreview.swift` (새) | 주소 검사, 일회용 링크 판정, 오픈 그래프 해석, 가져오기 |
| `host/Sources/Sender.swift` (새) | 텍스트 보내기, 사진 대기열, 클립보드 붙여넣기와 복원 |
| `host/probe/Probe.swift` (새, 배포 제외) | 0단계 구조 조사 도구. 구조 정보만 출력한다. |
| `host/tests/*.swift`, `host/tests/test_parser.py` | Swift 합성 검사. `main.swift`를 뺀 모든 소스와 함께 컴파일한다. |

## 작업

커밋 메시지 끝에는 `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`을 붙인다. `.claude/`는 커밋하지 않는다.

### 작업 0: 시작 준비

- [ ] `git status`로 지금 커밋되지 않은 변경을 확인한다. 실시간 동기화, 문서, 사양, 시안, 이 계획이 있다.
- [ ] `npm run build && npm test`를 실행한다. 기대 결과: 78개 통과.
- [ ] `.claude/`를 뺀 변경을 커밋한다.

  ```bash
  git add AGENTS.md README.ko.md docs extension host mockups
  git commit -m "feat: real-time list sync, room access spec and plan"
  ```

### 작업 1: 0단계 구조 조사 도구 (G0)

**파일:** 새로 `host/probe/Probe.swift`, `host/probe/Redact.swift`를 만든다. 검사는 `host/tests/RedactTests.swift`에 둔다.

**인터페이스:**

- 만드는 것: `func summarize(_ node: ProbeNode) -> ProbeSummary`
  - `ProbeSummary`에는 다음만 담긴다: 역할, 하위 역할, 속성 이름 목록, 동작 이름 목록, 자식 수, 프레임(정수로 반올림), 참/거짓 값.
  - 문자열 값, 제목, 설명은 담지 않는다.

**단계:**

- [ ] **실패하는 검사를 쓴다.** `redactNeverEmitsValues`: 제목이 `"합성-비밀"`이고 값이 `"합성-본문"`인 노드를 요약해 JSON으로 만든다. 결과에 두 문자열이 모두 없어야 한다. 역할 `"AXRow"`와 동작 `"AXPress"`는 있어야 한다.
- [ ] `python3 -m unittest discover -s host/tests -p 'test_parser.py'`를 돌려 실패를 확인한다. 기대 원인: `summarize` 없음.
- [ ] `summarize`를 구현한다.
- [ ] 같은 검사를 다시 돌려 통과를 확인한다.
- [ ] `Probe.swift`에 하위 명령을 만든다. 동작이 있는 명령은 나와의 채팅만 대상으로 한다.

  | 명령 | 하는 일 |
  |---|---|
  | `list` | 목록 창의 구조를 요약하고, 나와의 채팅 행이 제공하는 동작을 출력한다. 나와의 채팅 행은 `isSelf`로 고른다. |
  | `open <방법>` | 방 열기 방법 1과 2를 하나씩 시험한다. |
  | `room` | 방 창의 구조를 요약한다. 메시지 종류별 개수, 사진·이모티콘 요소의 프레임, 안 읽은 수 요소의 위치 관계, 입력창과 보내기 버튼의 속성·동작을 출력한다. |
  | `scroll` | 스크롤 막대 값을 바꾼 뒤 행 수가 어떻게 달라졌는지 출력한다. |
  | `capture` | 방 창 캡처의 성공 여부, 크기, 가려진 상태에서의 성공 여부를 출력한다. 화소 분산 값만 내보낸다. 사진 영역 주변의 배경 테두리 두께와 모서리 반지름도 재서 출력한다. |
  | `paste-check` | 합성 단색 PNG를 클립보드에 넣고, 메뉴로 붙여넣기한 뒤 확인 창의 구조를 요약한다. 그다음 "취소"를 누르고 클립보드를 원래대로 돌려놓는다. **보내지 않는다.** |
  | `close` | 방 창을 닫는다. |

  `open` 명령은 다음 세 가지도 기록한다.

  - 맨 앞 앱이 동작 전후에 바뀌었는가(참/거짓).
  - `CGWindowListCopyWindowInfo` 순서에서 카카오톡 창이 Aside 창보다 위에 있는가(참/거짓).
  - 카카오톡이 활성화되었는가(참/거짓).
- [ ] 사용자에게 조사 실행 확인을 받는다.
  - 카카오톡 메인 창을 열어 둔다. 나와의 채팅에는 안 읽은 메시지가 없어야 한다.
  - 도구를 실행하는 앱(터미널 또는 Claude)에 손쉬운 사용 권한과 화면 기록 권한이 필요할 수 있다.
- [ ] 다음 명령으로 빌드하고 실행한다. 출력은 스크래치 폴더에만 두고 저장소에는 넣지 않는다.

  ```bash
  swiftc -O -o host/.build/probe host/probe/*.swift
  ```
- [ ] 결과를 사양에 반영한다.
  - 사양에 "12a. 0단계 확인 결과" 절을 만든다.
  - 7.3, 7.4, 7.5, 7.6, 7.6a, 7.7a, 7.9의 "확인" 항목을 채운다.
  - 작업 7~9의 테스트 데이터 모양(합성 트리)을 이 계획에 적는다.
  - **G0에서 사용자 확인을 받는다.**
- [ ] 커밋한다.

  ```bash
  git commit -m "chore: add structure-only probe and record stage-0 findings"
  ```

### 작업 2: 이름 변경 Roomside → Sidechat (G1)

**파일 (수정):**

- `build/identity.json`의 `hostName`
- `scripts/build.py`: 번들 경로, 번들 ID, 이름, 서명 식별자, 표시 이름 "Sidechat 보조 앱"
- `scripts/install_host.py`: `HOST_NAME`, 설명, 실행 파일 경로
- `extension/src/bridge.mjs`: `connectNative` 이름과 요청 ID 접두사
- `extension/src/model.mjs`, `extension/src/sidepanel.mjs`: 클래스 이름
- `extension/manifest.json`, `extension/sidepanel.html`: 아이콘 경로
- 아이콘 파일 이름 바꾸기: `git mv extension/icons/roomside-*.png` → `sidechat-*.png`
- 검사 파일: `tests/native-interop.test.mjs`, `tests/test_install.py`, `extension/tests/*.test.mjs`
- 문서: `protocol/contract.md`, `host/README.md`, `README.ko.md`, `docs/HANDOFF.ko.md`. 지난 경위를 설명하는 곳만 Roomside를 남긴다.

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - `transport.test.mjs`: 연결 이름은 `'com.sidechat.host'`, 첫 요청 ID는 `'sidechat-1'`이어야 한다.
  - `test_install.py`: 등록 파일 이름은 `com.sidechat.host.json`이어야 한다.
  - `native-interop.test.mjs`: 실행 파일 경로는 `build/SidechatHost.app/Contents/MacOS/SidechatHost`여야 한다.
- [ ] `npm test`를 돌려 위 검사들이 실패하는지 확인한다.
- [ ] 이름을 바꾼다. 확장 ID와 `build/identity.json`의 `key`, `extensionId`, `origin`은 그대로 둔다.
- [ ] 다음을 확인한다.
  - `npm run build && npm test`가 전부 통과한다.
  - `git grep -i roomside -- ':!docs/*.md'`의 결과가 0줄이다(문서의 경위 설명은 제외).
- [ ] 커밋한다.

  ```bash
  git commit -m "refactor: rename internal names and host to Sidechat"
  ```
- [ ] **G1:** 메인 체크아웃에 합칠지 사용자에게 묻는다.
  - 합친 뒤 메인 체크아웃에서 `python3 scripts/install_host.py`로 새 이름을 등록한다. 실행 직전에 사용자 확인을 받는다.
  - 기존 `com.roomside.readonly.json`은 지우지 않고, 정리할지 묻는다.
  - 손쉬운 사용 권한을 다시 허용해야 하는지 사용자와 함께 확인한다.

### 작업 3: 프로토콜 확장 (매개변수, 명령별 상한, 새 오류, 속도 상한 180)

**파일 (수정):**

- `host/Sources/Protocol.swift`, `host/Sources/main.swift`
- `extension/src/bridge.mjs`
- 새 파일 `extension/src/protocol.mjs`
- `protocol/contract.md`
- `host/tests/test_host.py`, `host/tests/test_parser.py`(모든 소스에서 `main.swift`만 빼고 컴파일), `host/tests/ParserTests.swift`
- `extension/tests/transport.test.mjs`, `extension/tests/validation.test.mjs`

**인터페이스:**

- **요청 모양:** `{ version: 1, id, command, params? }`
  - 매개변수를 받는 명령은 `params`(객체)가 꼭 있어야 한다.
  - 나머지 명령은 `params`가 없어야 한다.
- **명령과 `params`:**

  | 명령 | `params` |
  |---|---|
  | `hello`, `getMockChats`, `getVisibleChats` | 없음 |
  | `openRoom` | `{chatId, title}` |
  | `getRoomMessages` | `{roomToken, position: "bottom" \| "older"}` |
  | `getRoomImage` | `{roomToken, imageId}` |
  | `showInKakao` | `{roomToken, itemId}` |
  | `getLinkPreview` | `{url}` |
  | `sendMessage` | `{roomToken, text, draftAtOpen, requestId}` |
  | `stagePhoto` | `{roomToken, format, base64}` |
  | `sendPhotos` | `{roomToken, stageIds, requestId}` |
  | `closeRoom` | `{roomToken, draft}` |

- **`hello` 응답:** `{ readOnly: false, capabilities: [위 13개] }`
- **새 오류 코드:**
  `ROOM_CHANGED`, `ROOM_AMBIGUOUS`, `ROOM_UNAVAILABLE`, `ROOM_TOKEN_INVALID`, `CAPTURE_DENIED`, `CAPTURE_FAILED`, `IMAGE_UNAVAILABLE`, `LINK_BLOCKED`, `LINK_SKIPPED`, `LINK_FAILED`, `PHOTO_INVALID`, `PHOTO_TOO_LARGE`, `SEND_BUSY`, `FOCUS_GUARD`, `REQUEST_TOO_LARGE`
- **확장 쪽 함수 (`protocol.mjs`):**
  - `validateParams(command, params)`: 잘못된 매개변수면 `INVALID_REQUEST`를 던진다.
  - `validateResponse(message, request)`: 명령별 데이터 모양과 크기 상한을 검사한다.
  - `responseLimit(command)`: 바이트 수를 돌려준다.
- **보조 앱 쪽 상수:**
  - `maximumFrameBytes = 29_360_128`(28MiB)
  - `maximumSmallRequestBytes = 65_536`
  - `maximumRequests = 180`

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - `test_host.py`
    - `test_large_frame_only_for_stagePhoto`: 65,537바이트짜리 `hello`는 `REQUEST_TOO_LARGE`를 받는다.
    - `test_oversized_frame`: 헤더가 29,360,129이면 `FRAME_TOO_LARGE`를 받는다.
    - `test_params_required_and_forbidden`: `openRoom`에 `params`가 없거나, `hello`에 `params`가 있으면 `REQUEST_INVALID`를 받는다.
    - `test_request_limit`: 181번째 프레임이 `REQUEST_LIMIT`를 받는다.
  - `ParserTests.swift`: 버짓 검사를 180으로 바꾼다.
  - `validation.test.mjs`: 명령마다 정상 응답 1개와 잘못된 응답 2개(모양, 크기)를 검사한다.
  - `transport.test.mjs`: `request('openRoom', {chatId:'visible-s-0', title:'합성'})`이 보내는 메시지가 `{version:1, id:'sidechat-2', command:'openRoom', params:{…}}`와 같아야 한다.
- [ ] `npm test`를 돌려 실패를 확인한다.
- [ ] 보조 앱 쪽을 구현한다.
  - `decodeRequest`가 `params`를 받는다. `params`의 키와 형식을 명령별로 정확히 검사하고, 알 수 없는 키는 거부한다.
  - 새 명령은 작업 5~9 전까지 `COMMAND_UNSUPPORTED`를 돌려준다.
- [ ] 확장 쪽을 구현한다.
  - `bridge.request(command, params)`를 만들고, 검사는 `protocol.mjs`로 옮긴다.
  - `hello` 응답 검사를 새 목록 기준으로 바꾼다.
- [ ] `npm run build && npm test`가 전부 통과하는지 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: extend native protocol with parameters and per-command limits"
  ```

### 작업 4: 방 메시지 병합 (순수 함수)

**파일:** 새로 `extension/src/thread-merge.mjs`를 만든다. 검사는 `extension/tests/thread-merge.test.mjs`에 둔다.

**인터페이스:**

```js
// Message: { kind, mine, sender, time, text, unreadCount, imageId?, itemId?, urls? }
export function messageKey(m) // [kind, mine, sender, time, text, imageId?] — unreadCount 제외
export function mergeThread(previous, incoming, mode /* 'bottom' | 'older' */)
  // → { messages, appended, prepended, gap }
```

**병합 규칙:**

- **`bottom` 모드:** `incoming`의 앞부분이 `previous`의 끝부분과 가장 길게 겹치는 지점을 찾는다. 겹친 뒤의 메시지는 끝에 붙인다. 겹친 메시지의 `unreadCount`는 `incoming` 값으로 바꾼다.
- **`older` 모드:** `incoming`의 끝부분이 `previous`의 앞부분과 겹치는 지점을 찾는다. 겹친 곳 앞의 메시지만 앞에 붙인다.
- **겹치는 곳이 없을 때:**
  - `bottom`이면 `gap: true`로 표시하고 `incoming`으로 바꾼다.
  - `older`이면 `gap: true`로 표시하고 아무것도 붙이지 않는다.

**단계:**

- [ ] **실패하는 검사를 쓴다.** 검사 이름은 다음과 같다.
  - `appends only new bottom messages`
  - `updates unread counts without duplicating`
  - `keeps two identical texts in order`(같은 글이 연달아 두 번 있는 경우)
  - `prepends older messages without duplicates`
  - `reports a gap when nothing overlaps`
- [ ] `node --test extension/tests/thread-merge.test.mjs`를 돌려 실패를 확인한다.
- [ ] 구현한다.
- [ ] 같은 명령을 다시 돌려 통과를 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: merge room snapshots without duplicates"
  ```

### 작업 5: 링크 미리보기 (보조 앱)

**파일:**

- 새로 `host/Sources/LinkPreview.swift`를 만든다.
- 검사는 `host/tests/LinkPreviewTests.swift`에 두고 `ParserTests.main`에서 부른다.
- `main.swift`에 `getLinkPreview` 분기를 넣는다.

**인터페이스:**

```swift
enum LinkDecision { case fetch, skipOneTime, reject }
func linkDecision(_ url: URL) -> LinkDecision
func isPublicAddress(_ address: [UInt8]) -> Bool          // 4바이트 또는 16바이트
func parseOpenGraph(_ html: Data, base: URL) -> OpenGraph // title, description, imageURL, siteName
final class LinkPreviewFetcher { init(session: URLSession = .ephemeralNoCookies); func preview(_ url: URL) async throws -> LinkPreview }
```

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - **주소 표:** 아래 주소는 모두 `false`이고, `93.184.216.34`와 `2606:2800:220:1::1`만 `true`다.
    `10.0.0.1`, `172.16.0.1`, `192.168.1.1`, `127.0.0.1`, `169.254.1.1`, `100.64.0.1`, `224.0.0.1`, `0.0.0.0`, `::1`, `fc00::1`, `fe80::1`, `ff02::1`, `::ffff:192.168.0.1`
  - **판정 표:**
    - `ftp://`와 `file://` → `reject`
    - `https://a.example/x?token=1`, `…/unsubscribe`, `…?code=…`, `…?signature=…` → `skipOneTime`
    - 그 밖의 `https://a.example/post` → `fetch`
  - **오픈 그래프:**
    - `og:title`, `og:description`, 상대 경로 `og:image`(주소를 절대 경로로 바꾼다), `og:site_name`을 읽는다.
    - `og`가 없으면 `<title>`과 `meta name=description`을 쓴다.
    - 1MB를 넘는 HTML은 앞부분만 읽는다.
  - **가져오기:** `URLProtocol` 대역을 써서 검사한다.
    - 요청에 `Cookie` 헤더가 없다.
    - 리디렉션 6번째에서 `LINK_FAILED`가 된다.
    - 리디렉션 대상이 사설 주소면 `LINK_BLOCKED`가 된다.
    - 5초가 넘으면 `LINK_FAILED`가 된다.
    - 이미지는 300KB 이하로 줄어든다.
    - 같은 URL은 한 번만 요청한다(캐시).
- [ ] `python3 -m unittest discover -s host/tests -p 'test_parser.py'`를 돌려 실패를 확인한다.
- [ ] 구현한다.
  - 임시 세션을 만든다. `httpCookieStorage = nil`, `httpShouldSetCookies = false`, `urlCache = nil`, 시간 제한 5초.
  - 요청 전마다 `getaddrinfo`로 주소를 풀어 검사한다.
  - 리디렉션 위임자가 횟수를 세고 대상을 다시 검사한다.
  - 동시 실행은 2개로 제한한다.
  - 이미지는 `CGImageSource`로 줄이고 JPEG로 만든다.
- [ ] 같은 검사를 다시 돌려 통과를 확인한다.
- [ ] `test_host.py`에 `test_link_preview_refuses_loopback`을 추가한다. `getLinkPreview {url:"http://127.0.0.1/"}`가 `LINK_BLOCKED`를 받아야 한다. 추가한 뒤 통과를 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: fetch link previews safely from the helper"
  ```

### 작업 6: 사진 자르기와 인코딩 (순수 함수)

**파일:**

- 새로 `host/Sources/ImageCrop.swift`를 만든다.
- 검사는 `host/tests/ImageCropTests.swift`에 둔다.

**인터페이스:**

```swift
func cropRect(element: CGRect, window: CGRect, scale: CGFloat, inset: CGFloat) -> CGRect // 캡처 이미지의 화소 좌표
func encodeJPEG(_ image: CGImage, maxBytes: Int, startQuality: CGFloat = 0.8) -> Data?   // 0.8부터 0.1씩 낮추고, 0.4에서도 크면 70%로 줄여 다시 시도
```

`inset` 값과 모서리 반지름은 작업 1에서 잰 값을 상수로 둔다.

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - `cropExcludesBackground`: 합성 이미지는 배경색 `#B2C7D9` 위에 둥근 모서리 사진이 있는 모양이다. `cropRect`와 `inset`으로 자른 결과에 배경색 화소가 없어야 한다. 모서리는 표시 반지름 안쪽만 검사한다.
  - `scaleTwoMapsPoints`: 배율 2에서 좌표가 화소 좌표로 맞게 바뀌어야 한다.
  - `encodeRespectsLimit`: 4000×3000 잡음 이미지를 `maxBytes` 690,000으로 인코딩한 결과가 690,000바이트 이하여야 한다. base64로 늘어난 뒤 900KB를 넘지 않게 하는 값이다.
- [ ] 검사를 돌려 실패를 확인한다.
- [ ] 구현한다.
- [ ] 검사를 다시 돌려 통과를 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: clean photo crop and size-capped JPEG encoding"
  ```

### 작업 7: 카카오톡 창 찾기와 방 세션 (G0 뒤)

**파일:**

- 새로 만든다: `host/Sources/KakaoApp.swift`, `RoomParser.swift`, `RoomSession.swift`
- 수정한다: `VisibleReader.swift`, `main.swift`
- 검사: `host/tests/RoomTests.swift`, `host/tests/test_static_guard.py`

**인터페이스:**

```swift
struct RoomMessage { kind, mine, sender, time, text, unreadCount, imageId, itemId, urls }
func parseRoom(_ root: RoomNode) throws -> [RoomMessage]   // RoomNode 모양은 G0 결과에 따름
final class RoomSession {
  func open(chatId: String, title: String) throws -> (token: String, title: String, members: Int?, draft: String)
  func read(token: String, position: Position) throws -> [RoomMessage]
  func close(token: String, draft: String) throws
}
struct FocusGuard { init(frontmost: () -> pid_t); func run<T>(_ body: () throws -> T) throws -> T } // 앞 앱이 바뀌면 FOCUS_GUARD
```

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - `RoomTests`
    - G0 결과로 만든 합성 방 트리마다 해석 결과를 확인한다. 대상은 텍스트, 내 메시지, 시스템 메시지, 사진, 이모티콘, 파일, 동영상, 안 읽은 수, URL 목록이다.
    - 모르는 구조이면 `STRUCTURE_UNEXPECTED`가 된다.
    - 열 때 행 제목이 다르면 `ROOM_CHANGED`가 된다.
    - **(검토 초점 1)** 같은 제목의 행이나 창이 둘이면 `ROOM_AMBIGUOUS`가 된다.
    - **(검토 초점 4)** 창이 사라지면 `ROOM_UNAVAILABLE`이 된다.
    - 모르는 토큰이면 `ROOM_TOKEN_INVALID`가 된다.
    - `closeAll()`은 Sidechat이 연 창만 닫고, 사용자가 원래 열어 둔 창은 남긴다. 보조 앱이 끝날 때(stdin EOF)도 `closeAll()`을 부른다.
    - 주입한 앞 앱 값이 동작 중에 바뀌면 `FocusGuard`가 `FOCUS_GUARD`로 멈춘다.
  - `test_static_guard.py`: 다음 이름이 `ShowInKakao.swift` 밖의 `host/Sources`에 나오면 실패한다.
    `activate(`, `NSApplication.shared.activate`, `kAXRaiseAction`, `"AXRaise"`, `kAXFrontmostAttribute` 쓰기, `CGEvent(mouseEventSource`
- [ ] 검사를 돌려 실패를 확인한다.
- [ ] 구현한다.
  - G0에서 확정한 열기, 스크롤, 닫기 방법을 쓴다.
  - 열기, 스크롤, 닫기는 모두 `FocusGuard`로 감싼다.
  - 목록 읽기는 `KakaoApp.listWindow()`를 쓴다. 이 함수는 주 창에 기대지 않는다.
  - `openRoom`, `getRoomMessages`, `closeRoom`을 연결한다.
  - 사진이나 이모티콘의 `imageId`와 `itemId`는 그 방 토큰 안에서만 쓸 수 있는 무작위 값이다.
- [ ] `npm run build && npm test`가 전부 통과하는지 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: open, read and close Kakao rooms without taking focus"
  ```

### 작업 8: 사진 캡처와 "카카오톡에서 보기"

**파일:**

- 새로 만든다: `host/Sources/Capture.swift`, `host/Sources/ShowInKakao.swift`
- 수정한다: `main.swift`
- 검사: `host/tests/RoomTests.swift`

**인터페이스:**

```swift
protocol WindowCapturer { func capture(windowID: CGWindowID) async throws -> (CGImage, scale: CGFloat) }
func roomImage(token: String, imageId: String, capturer: WindowCapturer) async throws -> (jpeg: Data, width: Int, height: Int)
func showInKakao(token: String, itemId: String) throws   // 사진이면 보기 창을 열고, 이모티콘이면 그 위치로 스크롤한 뒤 창을 앞으로 가져온다
```

**단계:**

- [ ] **실패하는 검사를 쓴다.** 대역 캡처기를 쓴다.
  - 권한이 없으면 `CAPTURE_DENIED`가 된다.
  - 창이 최소화되어 있으면 `CAPTURE_FAILED`가 된다.
  - 다른 방의 `imageId`이면 `IMAGE_UNAVAILABLE`이 된다.
  - 결과 JPEG는 690,000바이트 이하다.
- [ ] 검사를 돌려 실패를 확인한다.
- [ ] 구현한다.
  - `SCShareableContent`로 창을 찾는다.
  - `SCContentFilter(desktopIndependentWindow:)`와 `SCScreenshotManager`로 캡처한다.
  - 작업 6의 `cropRect`와 `encodeJPEG`를 쓴다.
  - `showInKakao`는 G0에서 확인한 방법을 쓴다.
- [ ] 검사를 다시 돌려 통과를 확인한다. `test_static_guard.py`도 통과해야 한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: capture room photos cleanly and show items in KakaoTalk"
  ```

### 작업 9: 보내기 (텍스트와 사진)

**파일:**

- 새로 만든다: `host/Sources/Sender.swift`
- 수정한다: `main.swift`
- 검사: `host/tests/SenderTests.swift`

**인터페이스:**

```swift
func normalizeForConfirm(_ text: String) -> String   // CRLF를 LF로 바꾸고, 끝의 공백과 줄바꿈을 없애고, NFC로 맞춘다
func sendText(token: String, text: String, draftAtOpen: String, requestId: String) throws -> SendResult // .sent, .unconfirmed, .draftChanged(String)
func stagePhoto(token: String, format: String, data: Data) throws -> String  // 최대 10장, 한 장 20MB, 허용 형식만
func sendPhotos(token: String, stageIds: [String], requestId: String) throws -> SendResult
struct PasteboardSnapshot { static func take(_ pb: NSPasteboard) -> Self; func restore(to pb: NSPasteboard) }
```

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - `normalizeForConfirm` 표: `"a \r\n"`은 `"a"`가 된다. 한글을 NFD로 쓴 글과 NFC로 쓴 글은 같은 결과가 된다.
  - 방을 열 때의 작성 중인 글과 지금 입력창 값이 다르면 `.draftChanged(지금 값)`가 된다.
  - 보내는 중에 두 번째 요청이 오면 `SEND_BUSY`가 된다.
  - 5초 안에 확인되지 않으면 `.unconfirmed`가 되고, 입력 설정 함수는 한 번만 호출된다(다시 보내지 않음).
  - `PasteboardSnapshot`을 고유 이름의 `NSPasteboard`로 검사한다.
    - 여러 항목과 형식이 원래대로 돌아오는지 확인한다.
    - **(검토 초점 5)** 붙여넣기 단계에서 오류를 던져도 클립보드가 원래대로 돌아오는지 확인한다.
  - `stagePhoto` 표: 형식이 `bmp`이면 `PHOTO_INVALID`, 20MB를 1바이트 넘으면 `PHOTO_TOO_LARGE`, 11번째 장이면 `PHOTO_INVALID`가 된다.
- [ ] 검사를 돌려 실패를 확인한다.
- [ ] 구현한다.
  - G0에서 확정한 입력과 보내기 동작을 쓰고, 모두 `FocusGuard`로 감싼다.
  - 사진은 다음 순서로 보낸다.
    1. `PasteboardSnapshot.take`로 지금 클립보드를 저장한다.
    2. 사진을 클립보드에 넣는다.
    3. 메뉴의 "붙여넣기"를 누른다.
    4. 확인 창이 뜨면 "전송"을 누른다.
    5. `defer`로 클립보드를 원래대로 돌려놓는다.
  - 전송 확인은 `parseRoom` 결과에 새 내 메시지가 생겼는지로 판단한다.
- [ ] `npm run build && npm test`가 전부 통과하는지 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: send text and photos without taking focus"
  ```

### 작업 10: 메신저 어댑터와 방 모델 (확장)

**파일:**

- 새로 만든다: `extension/src/kakao-adapter.mjs`, `extension/src/room-model.mjs`, `extension/src/mock-room.mjs`
- 수정한다: `extension/src/model.mjs`(`setListInterval(ms)`)
- 검사: `extension/tests/room-model.test.mjs`

**인터페이스:**

```js
// 어댑터는 메신저 공통 형태다. 인스타그램도 나중에 같은 모양으로 구현한다.
{ openRoom(chat), readRoom(token, position), getImage(token, imageId), showInKakao(token, itemId),
  getLinkPreview(url), sendText(token, text, draftAtOpen), stagePhoto(token, file), sendPhotos(token, stageIds), closeRoom(token, draft) }
export class RoomModel {
  constructor({ adapter, listModel, setTimer, clearTimer, roomIntervalMs = 2000 })
  open(chat); close(); loadOlder(); setDraft(text); send(); attach(files); removeAttachment(id)
  showInKakao(itemId); ensureImage(imageId); ensurePreview(url); setActive(visible)
  get state() // { status, title, members, messages, firstUnreadIndex, draft, draftNotice, sending, attachments, images, previews, loadingOlder, atStart, error }
}
```

**단계:**

- [ ] **실패하는 검사를 쓴다.** 대역 어댑터와 가짜 타이머를 쓴다. 검사 이름은 다음과 같다.
  - `opening prefills the Kakao draft`
  - `polls every 2 s and slows the list to 5 s while open`
  - `closing restores the list interval and writes the draft back`
  - `draftChanged refills and does not send`
  - `send locks until a result and never resends`
  - `(검토 초점 2) a send started in room A updates only room A after switching to room B`
  - `(검토 초점 4) ROOM_UNAVAILABLE stops polling and disables send`
  - `attach rejects non-images and files over 20MB with a reason`
  - `photos are sent before text`
  - `first unread index comes from the unread count at open, top when larger`
  - `opening another room closes the previous Sidechat-opened room`
  - `loadOlder prepends via mergeThread and stops at the start`
- [ ] `node --test extension/tests/room-model.test.mjs`를 돌려 실패를 확인한다.
- [ ] 구현한다. 병합은 작업 4의 `mergeThread`를 쓴다.
- [ ] 같은 명령을 다시 돌려 통과를 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: messenger adapter and room model"
  ```

### 작업 11: 새 사이드바 화면

**파일:**

- 새로 만든다: `extension/src/compose.mjs`, `extension/src/view-list.mjs`, `extension/src/view-room.mjs`
- 수정한다: `extension/sidepanel.html`, `extension/src/sidepanel.css`, `extension/src/sidepanel.mjs`
- 검사: `extension/tests/compose.test.mjs`

**화면 기준:** 시안 v4(`mockups/sidebar-aside.html`)의 토큰, 배치, 유리 배경, 시스템 글꼴을 따른다. 여기에 사양 8절의 요소를 더한다.

- 안 읽은 사람 수
- 링크 카드와 간단한 링크 줄
- "이모티콘" 표시와 "카카오톡에서 보기" 버튼
- 사진 격자(폭 240px, 둥근 모서리로 가림)
- 첨부 미리보기, 끌어다 놓기 표시, 보내는 중·보냄·확인 실패 상태
- 작성 중인 글 안내, 지난 메시지 진행 표시
- 위를 보고 있을 때 띄우는 "새 메시지" 버튼
- 새 오류 코드의 한국어 안내 문구(작업 3의 코드 목록)

**인터페이스:**

```js
export function shouldSend(event) // Enter이면서 !shiftKey && !isComposing && keyCode !== 229
export function splitLinks(text)  // [{ text } | { url }]
export function checkAttachment(file) // { ok } | { ok: false, reason: 'type' | 'size' }
```

**단계:**

- [ ] **실패하는 검사를 쓴다.**
  - **(검토 초점 3)** `shouldSend`: 조합 중인 Enter, Shift+Enter, `keyCode` 229는 모두 `false`다.
  - `splitLinks`: `"보세요 https://a.example/x)"`에서 URL은 `https://a.example/x`이고, 닫는 괄호는 텍스트로 남는다.
  - `checkAttachment` 표: 형식과 크기를 검사한다.
- [ ] `node --test extension/tests/compose.test.mjs`를 돌려 실패를 확인한다.
- [ ] `compose.mjs`를 구현한다. 그다음 화면 모듈을 만들어 `sidepanel.mjs`에서 `SidechatModel`, `RoomModel`, `kakaoAdapter`를 잇는다. 미리보기에서는 `mock-room.mjs`를 쓴다.
  - 링크는 `chrome.tabs.create`로 새 탭에서 연다.
  - 이미지는 데이터 URL로만 표시한다.
- [ ] 같은 검사를 다시 돌려 통과를 확인한다. `npm test`도 전부 통과해야 한다.
- [ ] 미리보기로 화면을 확인한다.
  - `npm run preview`로 열고 내장 브라우저에서 본다.
  - 라이트·다크와 폭 320, 400, 480에서 다음 흐름을 확인한다: 목록 → 방 → 링크 카드 → 사진 → 첨부와 끌어다 놓기 → 보내는 중 → 보냄.
  - 콘솔 오류가 0개여야 한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "feat: Aside-style sidebar with room view"
  ```

### 작업 12: 실제 기기 확인과 문서 (G2)

- [ ] 사용자에게 다음을 확인받는다.
  - 브랜치를 합칠지
  - 새 호스트 이름을 등록할지
  - 손쉬운 사용과 화면 기록 권한을 허용할지
  - 출시 전 실제 테스트의 범위: 쓸 방, 할 동작(보내기 포함 여부), 출력해도 되는 내용
- [ ] 허용 범위 안에서 사양 11절의 AC1~AC18을 확인한다.
  - AC7은 동작 전후의 맨 앞 앱을 참/거짓으로 기록한다.
  - 사용자가 직접 확인해야 하는 항목은 사용자에게 요청한다.
- [ ] 문서를 고친다.
  - `README.ko.md`, `docs/HANDOFF.ko.md`: 기능, 검증 결과, 미검증 범위, 권한 안내
  - `protocol/contract.md`: 새 명령
  - 사양: "12a. 0단계 확인 결과"와 실제 확인 결과
- [ ] `npm run build && npm test`가 전부 통과하는지 확인한다.
- [ ] 커밋한다.

  ```bash
  git commit -m "docs: record room features and device verification"
  ```

## 추가 작업: 전체 채팅 목록 동기화 (2026-10-31 사용자 승인, 사양 7.12)

- [x] 확장: `chat-index.mjs`에 합치기·찾기, `model.mjs`에 16개→20개씩 동기화, 방이 열린 동안 멈춤, 오류에도 찾은 방 유지.
- [x] 프로토콜: `getChatPage`, 목록 데이터의 `firstRow`·`rowCount`·`nextRow`, `openRoom`의 `preview`·`time`, 요청 상한 1분 600번.
- [x] 호스트: `ChatList.swift`에 스크롤·페이지 읽기·방 찾기·맨 위로 되돌리기. 카카오톡이 맨 앞이면 스크롤하지 않는다.
- [x] 파서: 지난해 시각 형식, 빈 시각, 미리보기 안의 `AXUnknown`, 모양을 모르는 줄 건너뛰기.
- [x] 화면: 60줄씩 그리기, 진행 표시, 전체 검색.
- [x] 측정용 빌드로 실제 목록 1,976개 확인(숫자만 출력, 방은 열지 않음).
- [x] 정식 빌드로 화면 밖의 방 열기(2026-11-01, 사양 12c).

## 추가 작업: 다른 Space의 창 찾기·유리 배경 (2026-10-31, 사양 7.13·7.14)

- [x] 호스트: `KakaoApp.swift`에 비공개 함수로 창 찾기, 목록 창 기억, 메인 창 후보, `isGone`. 방 생존 확인을 창 목록에서 분리.
- [x] 호스트: 앱 조회가 잠깐 비어도 살아 있는 프로세스를 계속 쓴다.
- [x] 호스트: `Wallpaper.swift`와 `getWallpaper`.
- [x] 확장: `backdrop.mjs`, 패널 뒤 레이어, 다시 보일 때 새로 받기, `KAKAO_FULL_SCREEN` 문구.
- [x] 측정용 빌드로 공개 API를 끄고 나와의 채팅 열기·읽기·닫기(숫자만 출력).
- [ ] 실제 전체 화면에서 방 열기·사진 캡처.
- [x] Aside 패널에서 유리 배경 확인(샘플·연결 전 상태, 스크린샷과 픽셀 값).
- [x] 패널 바탕을 강제로 투명하게 하는 실험. 실제 화면에서 단색만 보여 채택하지 않음(어두운 화면).

## 추가 작업: 사진 보내기 실제 경로 (2026-11-01, 사양 7.6a·12c)

- [x] 호스트: 입력창의 오른쪽 클릭 메뉴로 붙여넣기, 포커스 창에서 확인 시트 찾기, "N개 전송" 버튼.
- [x] 파서: 사진 묶음의 내 메시지 판단을 묶음 전체의 영역으로.
- [x] Aside 패널에서 나와의 채팅에 텍스트, 사진 1장, 사진 2장 보내기.
- [x] "이모티콘 보기" 확인(나와의 채팅, 이모티콘과 글이 붙은 이모티콘).

## 추가 작업: 사용자 확인 후 수정 (2026-11-01, 사양 6.8·7.10·12c)

- [x] 모델: 목록 읽기 시간 초과가 한 번이면 안내하지 않고, 두 번 연속일 때만 안내.
- [x] 파서: 숫자와 시각이 붙은 글자를 나눠 읽어 보낸 사람·시각·안 읽은 사람 수를 바로잡기.
- [x] 패널: 연결 유지와 마지막 방을 기억해 다시 열 때 샘플을 거치지 않고 돌아가기(`extension/src/resume.mjs`, `storage` 권한).
- [x] 방 열기: 시간 초과면 한 번 더 시도.
- [x] Aside 패널에서 나와의 채팅을 연 채 닫았다 다시 열기 3회.
- [x] 다시 열 때 카카오톡이 앞으로 나오지 않는지 확인(맨 앞 앱 기록).
- [x] 패널: 쓰는 동안 작성 중인 글을 메모리에 보관해 패널을 닫았다 열어도 남기기.
- [x] Aside 패널에서 패널 닫기, 뒤로 가기, 지우기, 보낸 뒤 입력창 확인.
- [x] `카카오톡에서 보기`: 스크롤 막대로 항목 위치로 이동, 실제 기기 확인.
- [x] 캡처를 하나씩 요청하고, 카카오톡이 맨 앞이면 화면 밖 캡처를 기다리기(`KAKAO_IN_USE`).
- [x] 호스트가 카카오톡에 맨 앞 여부를 직접 묻기.
- [x] `FocusGuard`와 `frontmostIsFullScreen`의 맨 앞 앱 값 바로잡기. `FocusGuard`는 방 열기에만 남겼다. 이 문서 앞쪽의 "모두 `FocusGuard`로 감싼다"는 당시 계획이다(사양 12c).
- [ ] 실제 방에서 안 읽은 사람 수 표시 확인.

## 사양 대조

| 사양 | 작업 |
|---|---|
| G1 방 열기 | 7, 10, 11 |
| G2 메시지와 안 읽은 사람 수 | 7, 11 |
| G3 방 실시간 갱신 | 10 |
| G4 지난 메시지 | 4, 7, 10 |
| G5 깔끔한 사진 | 6, 8 |
| G6 링크 미리보기 | 5, 11 |
| G7 이모티콘 "카카오톡에서 보기" | 8, 11 |
| G8 텍스트 보내기와 작성 중인 글 | 9, 10, 11 |
| G8a 사진 보내기 | 9, 10, 11 |
| G9 방해하지 않기 | 1, 7, 8, 9 |
| G10 화면 | 11 |
| 이름 변경(7.11) | 2 |
| 속도·크기 상한(7.8, 7.2) | 3 |
| 데이터 보관(7.10) | 5, 8, 9 (메모리만, 정적 검사) |
| 검증 규칙(10절) | 1, 12 |
| 전체 목록 동기화(7.12) | 추가 작업 |
| 다른 Space의 창 찾기(7.13), 유리 배경(7.14) | 추가 작업 |
