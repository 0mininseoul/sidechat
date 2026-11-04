# Sidechat 첫 베타 구현 계획

> **에이전트용:** 이 계획은 `superpowers:executing-plans`로 작업마다 진행한다. 단계는 체크박스(`- [ ]`)로 추적한다.

**목표:** 설계 문서의 만드는 순서 중 사용자 승인이나 외부 계정 없이 할 수 있는 코드(0단계 안전 작업, 4단계 패널)를 끝내고, 나머지는 승인 항목으로 넘긴다.

**구조:** 호스트(Swift)는 보내기 전 방 확인, 잠금, 버전 정보를 더한다. 확장(ES 모듈)은 같은 규칙을 패널 상태로 받고, 샘플을 미리보기 전용으로 옮기고, 오류별 안내와 터미널 테마를 더한다. 새 외부 의존성은 없다.

**기술:** Swift(`swiftc`), Chrome Native Messaging, ES 모듈, `node --test`, Python `unittest`.

**사양:** [docs/beta-release-spec.ko.md](beta-release-spec.ko.md)(2026-11-02 승인), [docs/room-access-spec.ko.md](room-access-spec.ko.md)(개정 4, 승인됨), [protocol/contract.md](../protocol/contract.md).

## 전체 제약

- 커밋은 이 브랜치에만 한다. 원격이 없고 push하지 않는다. `.claude/`는 커밋하지 않는다.
- 사용자가 승인하기 전에는 4단계 작업을 main에 합치지 않는다. main은 Aside가 실제로 불러오는 코드다. 2026-11-02 사용자 승인으로 A절 작업을 합쳤다.
- 실제 카카오톡: 나와의 채팅은 열기·읽기·보내기, 시험방E방은 열기만. 나머지 방은 열지 않는다(2026-11-02 사용자 재확인).
- 결과 출력은 정적 코드, 개수, 참/거짓만. 실제 이름과 본문을 도구 출력, 파일, 커밋에 넣지 않는다.
- 카카오톡을 앞으로 가져오지 않는다. `kAXFrontmostAttribute`는 `ShowInKakao.swift`에서만 쓴다(`host/tests/test_static_guard.py`).
- 등록 파일(`NativeMessagingHosts/*.json`)을 만들거나 바꾸지 않는다.
- 새 외부 의존성을 넣지 않는다. Sparkle은 승인 뒤 3번 단계에서 다룬다.
- 대화 내용은 디스크에 남기지 않는다. 테마와 연결 유지 값만 `localStorage`에 둔다.
- 실제 터미널이나 다른 프로그램을 흉내 내는 이름과 로고는 쓰지 않는다.
- 코드 변경은 `npm run build` 뒤 `npm test`가 통과해야 커밋한다.

## 검토 초점

1. 창 제목이 목록 이름과 표기만 다른 경우(자모 분리, 앞뒤 공백): 같은 방으로 보고 보내야 한다. 작업 1의 `windowIsRoom` 시험으로 고정한다.
2. 패널을 닫자마자 다시 열어 앞 호스트가 아직 잠금을 쥔 경우: 쓰던 글과 마지막 방이 남고 자동으로 이어져야 한다. 작업 5의 시험으로 고정한다.
3. 목록을 다 읽기 전에 이미 열린 창이 있는 방을 누른 경우: 잘못된 방을 쓰지 않고, 글을 잃지 않고, 다시 누를 수 있어야 한다. 작업 1의 시험으로 고정한다.
4. 터미널 테마에서 `[사진]`을 누르기 전: 캡처가 일어나면 안 된다. 작업 8의 시험으로 고정한다.
5. 옛 호스트의 `hello`처럼 새 키가 없는 응답: 끊지 말고 새 버전 설치를 안내해야 한다. 작업 4의 시험으로 고정한다.

---

## A. 승인 없이 진행 (이 브랜치)

### 작업 1: 대상 방 확인 (사양 6.7, AC9)

**파일:** `host/Sources/RoomParser.swift`, `host/Sources/RoomSession.swift`, `host/Sources/Protocol.swift`, `host/Sources/main.swift`, `host/tests/RoomTests.swift`, `extension/src/protocol.mjs`, `extension/src/kakao-adapter.mjs`, `extension/src/chat-index.mjs`, `extension/src/sidepanel.mjs`, `extension/src/resume.mjs`, `extension/tests/*`, `protocol/contract.md`

**만드는 것:**
- `func windowIsRoom(title: String?, room: String) -> Bool`: 앞뒤 공백을 빼고 NFC로 맞춘 뒤 같으면 참. 제목이 없으면 거짓.
- `func checkReuse(titleRows: Int?) throws`: `nil`이면 `HostError.roomListPending`, 2 이상이면 `.roomAmbiguous`, 1이면 통과.
- `RoomRegistry.add(_ window: Window, title: String)`, `Entry.title`.
- `HostError.roomMismatch`(`ROOM_MISMATCH`), `HostError.roomListPending`(`ROOM_LIST_PENDING`).
- `openRoom` 매개변수 `titleRows`: 1 이상의 정수 또는 `null`. 필수 키다.
- `export function titleRows(chats, title, synced)`: `synced`가 거짓이면 `null`.

- [x] **1단계: 실패하는 시험 작성**
  - `windowIsRoom("나의 방 ", room: "나의 방") == true`, NFD와 NFC가 다른 같은 글자는 참, 다른 이름과 `nil`은 거짓.
  - `checkReuse(titleRows: 1)` 통과, `2`는 `ROOM_AMBIGUOUS`, `nil`은 `ROOM_LIST_PENDING`.
  - 확장: `titleRows`가 없거나 0이면 `INVALID_REQUEST`. `titleRows(chats, 'A', true)`는 같은 이름 줄 수, `synced=false`면 `null`.
  - `ROOM_LIST_PENDING`으로 복귀에 실패해도 `resume`이 `leave`를 부르지 않는다.
- [x] **2단계: `npm run test:host`와 `npm run test:frontend`로 실패 확인**
- [x] **3단계: 구현**
  - `RoomSession.open`: 제목이 같은 창이 이미 있으면 `checkReuse(titleRows:)`를 먼저 부른다. 새로 연 창은 제목이 나타나기를 최대 1초 기다려 `windowIsRoom`으로 확인하고, 다르면 그 창을 닫고 `.roomMismatch`를 던진다.
  - `sendText`, `sendPhotos`: 입력창을 건드리기 전에 `entry.title`과 창 제목을 비교하고, 다르면 `.roomMismatch`를 던진다.
  - 패널 문구: `ROOM_MISMATCH` "열었던 방과 창이 달라 보내지 않았어요. 목록에서 다시 열어 주세요." `ROOM_LIST_PENDING` "목록을 다 읽은 뒤 다시 눌러 주세요."
  - `resume`은 `reopen`이 `'keep'`을 돌려주면 `leave`를 부르지 않는다. 패널은 복귀 실패 코드가 `ROOM_LIST_PENDING`이나 `HOST_BUSY`면 `'keep'`을 돌려준다.
- [x] **4단계: `npm run build && npm test` 통과 확인**
- [x] **5단계: 커밋** `fix: check the room window before sending`

### 작업 2: 시각 형식

**파일:** `host/Sources/RoomParser.swift`, `host/tests/ParserTests.swift`, `extension/src/room-model.mjs`, `extension/src/sidepanel.mjs`, `extension/tests/room-model.test.mjs`

**만드는 것:**
- `func looksLikeTime(_ value: String?) -> Bool`: `\d{1,2}:\d{2}`를 포함하고 그 밖의 글자가 오전, 오후, AM, PM, 숫자, 공백뿐이면 참.
- `export function timesUnreadable(messages)`: `date`, `system`을 뺀 메시지가 하나 이상이고 그중 시각이 있는 메시지가 없으면 참.

- [x] **1단계: 실패하는 시험 작성:** `13:05`, `PM 1:05`, `1 13:05`가 이름으로 쓰이지 않는다. `timesUnreadable([{kind:'text',time:null}]) === true`, 시각이 하나라도 있으면 거짓, 빈 목록과 `date`만 있으면 거짓. 방을 읽어 참이면 상태가 `error: 'TIME_FORMAT_UNSUPPORTED'`, `canSend: false`다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현.** 문구: "이 시각 표시는 아직 지원하지 않아요. 시스템 설정에서 24시간제를 끄면 쓸 수 있어요."
- [x] **4단계: 통과 확인**
- [x] **5단계: 커밋** `fix: never take a time for a sender and stop on unknown time formats`

### 작업 3: 허용 출처 목록

**파일:** `scripts/build.py`, `host/Sources/Protocol.swift`, `host/Sources/main.swift`, `host/tests/test_host.py`, `protocol/contract.md`

**만드는 것:** `func originAllowed(_ origin: String, allowed: [String]) -> Bool`, 생성 상수 `allowedExtensionOrigins: [String]`, 생성 상수 `hostVersion`(작업 4). `build.py`는 `identity['origin']`과 `identity.get('extraOrigins', [])`를 합쳐 쓴다. 지금 `identity.json`은 바꾸지 않는다. 등록 파일 생성 코드도 바꾸지 않는다.

- [x] **1단계: 실패하는 시험 작성:** 목록의 둘째 출처로 실행하면 `hello`가 답하고, 목록 밖 출처는 `ORIGIN_DENIED`로 끝난다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현.** 형식 정규식 검사는 유지한다.
- [x] **4단계: 통과 확인**
- [x] **5단계: 커밋** `feat: allow a list of extension origins`

### 작업 4: 버전 규칙

**파일:** `scripts/build.py`, `host/Sources/main.swift`, `host/tests/test_host.py`, `extension/src/protocol.mjs`, `extension/src/model.mjs`, `extension/src/sidepanel.mjs`, `extension/tests/*`, `tests/native-interop.test.mjs`, `protocol/contract.md`

**만드는 것:**
- `hello` 응답에 `hostVersion`, `minExtensionVersion`. 값은 `package.json`의 `version`과 생성 상수 `minimumExtensionVersion = "0.1.0"`.
- `export function compareVersions(a, b)`: `major.minor.patch`를 숫자로 비교해 -1, 0, 1. 형식이 틀리면 `0.0.0`으로 본다.
- `export const MIN_HOST_VERSION = '0.1.0'`.
- `validateHello`는 모르는 키와 모르는 명령을 허용하고, 모르는 명령은 `capabilities`에서 뺀다.
- `SidechatModel`의 `extensionVersion` 옵션. 호스트가 낮으면 오류 `HOST_UPDATE_NEEDED`, 확장이 낮으면 `EXTENSION_UPDATE_NEEDED`로 연결을 끝낸다.

- [x] **1단계: 실패하는 시험 작성:** `compareVersions('0.10.0','0.9.9') === 1`. 키가 없는 옛 `hello`는 끊기지 않고 `HOST_UPDATE_NEEDED`가 된다. 모르는 키와 모르는 명령이 있어도 연결된다. 호스트의 `hello`에 두 키가 있다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현.** 패널 문구는 "새 버전을 설치해 주세요"와, `manifest.update_url`이 있으면 "확장 업데이트를 기다려 주세요", 없으면 "확장을 다시 불러와 주세요".
- [x] **4단계: 통과 확인**
- [x] **5단계: 커밋** `feat: agree on versions in hello`

### 작업 5: 호스트 하나만 실행

**파일:** `host/Sources/HostLock.swift`(새 파일), `host/Sources/Protocol.swift`, `host/Sources/main.swift`, `host/tests/test_host.py`, `extension/src/model.mjs`, `extension/src/room-model.mjs`, `extension/src/sidepanel.mjs`, `extension/tests/*`, `protocol/contract.md`

**만드는 것:**
- `final class HostLock { init(path: String); func acquire() -> Bool; private(set) var held: Bool }`: `open`과 `flock(LOCK_EX | LOCK_NB)`. 폴더가 없으면 0700으로 만든다. 프로세스가 끝나면 풀린다.
- 카카오톡을 건드리는 명령 집합 `kakaoCommands`: `getVisibleChats`, `getChatPage`, `openRoom`, `getRoomMessages`, `closeRoom`, `getRoomImage`, `getRoomDate`, `showInKakao`, `sendMessage`, `stagePhoto`, `sendPhotos`.
- 시험과 개발에서 경로를 바꾸는 환경 변수는 두지 않는다. 합성 빌드(`SIDECHAT_SYNTHETIC`)만 임시 폴더를 쓴다.
- `HostError.hostBusy`(`HOST_BUSY`). `finish`는 `lock.held`일 때만 카카오톡을 건드린다.
- 확장: `HOST_BUSY`는 1초마다 다시 시도하고 8초가 지나면 연결을 끝내고 "다른 창에서 사용 중이에요. 다 쓴 뒤 다시 연결해 주세요."를 보여 준다. 방 열기도 같은 간격으로 다시 시도한다.

- [x] **1단계: 실패하는 시험 작성:** 두 프로세스가 같은 경로를 잠그면 둘째는 거짓, 첫째가 끝나면 참. 잠기지 않은 호스트가 `hello`, `getWallpaper`, `openCaptureSettings`, `getMockChats`에 답한다. 모델은 `HOST_BUSY` 3번 뒤 성공하면 오류를 보이지 않고, 8초를 넘기면 오프라인과 `HOST_BUSY`가 된다. 방 복귀가 `HOST_BUSY`로 끝나면 마지막 방과 글이 남는다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현**
- [x] **4단계: 통과 확인**
- [x] **5단계: 커밋** `feat: let only one host touch KakaoTalk`

### 작업 6: 샘플을 미리보기로 옮기고 바로 연결

**파일:** `extension/src/model.mjs`, `extension/src/sidepanel.mjs`, `extension/src/resume.mjs`, `extension/sidepanel.html`, `extension/tests/*`

**만드는 것:**
- `SidechatModel` 옵션 `sampleChats = null`. 함수가 있으면 샘플 모드로 시작하고, `null`이면 `source: 'kakao-visible'`로 시작하며 `setSource('mock')`을 거부한다.
- 패널은 `chrome.runtime.connectNative`가 없을 때만 `mock-data.mjs`, `mock-room.mjs`를 동적으로 불러온다.
- `readLive`는 `'1'`이나 값 없음이면 연결, `'0'`이면 연결 안 함. `saveLive`는 끊을 때 `'0'`을 쓴다.
- 확장에서는 `source` 칩을 숨긴다.

- [x] **1단계: 실패하는 시험 작성:** 옵션 없는 모델은 샘플 채팅이 없고 `kakao-visible`이다. 저장값이 없으면 `readLive`가 참, `'0'`이면 거짓. 끊으면 `'0'`이 저장된다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현.** 연결 전 문구는 "연결하면 카카오톡 채팅 목록을 실시간으로 보여줘요."를 유지한다.
- [x] **4단계: 통과 확인, `npm run preview`로 샘플이 나오는지 확인**
- [x] **5단계: 커밋** `feat: start connected and keep samples to the preview`

### 작업 7: 오류별 안내

**파일:** `extension/src/bridge.mjs`, `extension/src/sidepanel.mjs`, `extension/src/errors.mjs`(새 파일), `extension/tests/*`, `host/Sources/KakaoApp.swift`, `host/Sources/main.swift`, `host/Sources/Protocol.swift`, `protocol/contract.md`

**만드는 것:**
- `export function disconnectCode(message)`: Chrome의 `lastError` 문구를 정적 코드로 바꾼다. "not found"는 `HOST_MISSING`, "forbidden"은 `HOST_FORBIDDEN`, 나머지는 `DISCONNECTED`. 문구 자체는 저장하지 않는다.
- `export const ERROR_HELP`: 코드마다 `{ text, action }`. `action`은 `'accessibility'`, `'reconnect'`, `null` 중 하나.
- 호스트 명령 `openAccessibilitySettings`: 사용자가 패널 버튼을 눌렀을 때만 `AXIsProcessTrustedWithOptions`의 요청을 띄운다. 카카오톡을 건드리지 않고 잠금도 쓰지 않는다.
- 설계의 `WINDOW_UNAVAILABLE`, `KAKAO_FULL_SCREEN` 안내에 두 가지 방법(모든 데스크탑 지정, 같은 데스크탑으로 옮기기)을 넣는다.

- [x] **1단계: 실패하는 시험 작성:** 두 Chrome 문구가 코드로 바뀐다. 모든 호스트 오류 코드에 안내가 있다(`Protocol.swift`의 코드를 읽어 대조). `AX_NOT_TRUSTED`만 `action: 'accessibility'`다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현.** 배너 안에 버튼 하나를 둔다.
- [x] **4단계: 통과 확인**
- [x] **5단계: 커밋** `feat: say what to do next for each error`

### 작업 7a: 진단 복사 (계획에 없던 작업)

설계의 `진단`을 넣었다. `extension/src/diagnostics.mjs`, `host/Sources/Diagnostics.swift`, 명령 `getDiagnostics`. 항목을 하나씩 이름으로 고르므로 대화 내용이 들어갈 길이 없다.

- [x] 시험 먼저 작성, 구현, 전체 검사, 커밋 `feat: copy a diagnostic report with no conversation in it`

### 작업 8: 터미널 테마

**파일:** `extension/src/theme.mjs`(새 파일), `extension/src/terminal-view.mjs`(새 파일), `extension/src/view-room.mjs`, `extension/src/view-list.mjs`, `extension/src/sidepanel.mjs`, `extension/src/sidepanel.css`, `extension/sidepanel.html`, `extension/tests/theme.test.mjs`

**만드는 것:**
- `readTheme(storage)`, `saveTheme(storage, theme)`: `'glass'` 또는 `'terminal'`, 키 `sidechat.theme`, 기본 `'glass'`.
- `clock(time)`: `오후 1:05` → `13:05`, `오전 12:10` → `00:10`, `오전 9:05` → `09:05`, 없으면 `--:--`.
- `terminalLines(messages)`: 메시지마다 `{ clock, who, kind, text, imageId, itemId }`. 시각이 없는 메시지는 같은 사람의 다음 메시지 시각을 쓴다. `who`는 내 메시지면 `나`.
- `renderTerminal(container, room, handlers, opened)`: 사진은 `[사진]` 버튼. `opened`에 있는 사진만 `onImage`를 부르고 그린다.

- [x] **1단계: 실패하는 시험 작성:** 위 `clock` 값들. 시각 채우기. `[사진]`을 누르기 전에는 `onImage` 호출이 0번이고, 누르면 1번이다. 저장값이 이상하면 `'glass'`다.
- [x] **2단계: 실패 확인**
- [x] **3단계: 구현.** 어두운 단색 배경, 고정폭 글꼴, 말풍선과 배경 사진 없음. 목록과 방 모두 적용한다. 칩으로 바로 바꾼다.
- [x] **4단계: 통과 확인, 미리보기에서 두 테마와 320·420·600폭 확인**
- [x] **5단계: 커밋** `feat: add a terminal theme`

### 작업 9: 실제 기기 확인 (승인된 범위만)

Mac에 입력이 없을 때만 한다. 맨 앞 앱이 카카오톡이면 하지 않는다.

- [x] Aside 전체 화면에서 목록 전체 읽기, 나와의 채팅 열기·읽기·사진·글·사진 보내기, 패널 닫았다 열기, 닫기.
- [x] 작업 1 뒤 나와의 채팅과 시험방E방을 열어 `windowIsRoom`이 참인지 개수로만 확인한다. 시험방E방에서는 보내지 않는다.
- [x] 결과를 사양 12c와 설계 문서의 열린 질문에 적는다.

### 작업 10: 문서 맞추기

**파일:** `docs/room-access-spec.ko.md`, `docs/HANDOFF.ko.md`, `README.ko.md`, `protocol/contract.md`

- [x] 사양 6.8의 샘플 시작 문구를 사용자 결정(2026-11-02)에 맞춘다.
- [x] 영어판이 있는 문서는 두 언어를 함께 고친다.
- [x] HANDOFF의 `모든 데스크탑` 지정 문구를 사양 7.13에 맞춘다.
- [x] 커밋 `docs: record what the beta work changed`

### 계획과 달라진 결정

- 작업 1: `resume`이 `'keep'`을 받는 대신 `keep` 콜백을 받는다. 동작은 같고 시험하기 쉽다. 틀렸을 때 비용: 함수 하나.
- 작업 3·4: 같은 생성 파일과 시험을 함께 바꿔 한 커밋으로 묶었다. 틀렸을 때 비용: 없음.
- 작업 4: `openRoom`이 바뀌어 버전을 0.1.2로 올리고 양쪽 최소 버전도 0.1.2로 했다. 틀렸을 때 비용: 숫자 하나.
- 작업 5: 읽기와 방 열기가 따로 다시 시도하지 않고, `hello` 뒤에 `claimHost` 한 번으로 잠금을 잡는다. 따로 기다리면 8초 뒤 두 쪽의 판단이 어긋나 마지막 방을 잃는다. 틀렸을 때 비용: 명령 하나.
- 실기 시험에서 찾은 문제: 다른 데스크탑의 창은 지난 메시지가 0.6초 안에 늘지 않았다. 줄이 늘 때까지 최대 3초 기다리게 고쳤다.
- 시험방E방은 안 읽은 수가 `확인 불가`였다. 앞선 시험의 "안 읽은 것이 없을 때만 연다"는 내 기준이었고, 사용자 허용 범위는 열기이므로 한 번 열고 닫았다. 안 읽은 메시지가 있었다면 읽음 처리됐다.

## A2. 2번 단계: 설치 앱과 사용량 (2026-11-03 사용자 "남은 작업 완료해", 설치 화면 흐름 승인)

설치 화면은 승인된 다섯 단계(확인 → 사용량 → 설치 → 확장 → 끝)와 `Sidechat › 제거…` 메뉴를 따른다. 사용량은 사양 7.10(2026-11-03 개정)을 따른다. 3번 단계(스토어, Sparkle)는 설계대로 첫 2명의 일주일 결과를 본 뒤 시작한다.

### 작업 11: 보조 프로그램의 사용량 저장과 전송

**파일:** `host/Sources/Usage.swift`(새 파일), `host/Sources/main.swift`, `host/Sources/Protocol.swift`, `host/tests/UsageTests.swift`, `host/tests/test_host.py`, `protocol/contract.md`

- `UsageStore`: `~/Library/Application Support/Sidechat/usage.json`에 `consent`(참·거짓·없음), `installId`(UUID), 날짜별 숫자(`panelOpens`, `roomOpens`, `messagesSent`, `theme`)를 둔다. 읽고 쓰기는 `usage.lock`을 `flock`으로 잡고 임시 파일을 바꿔 끼운다. 대화 정보는 넣지 않는다.
- 숫자는 동의가 참일 때만 센다. `claimHost` 성공 → 패널, `openRoom` 성공 → 방, `sendMessage`의 `sent`·`unconfirmed` → 1, `sendPhotos`의 `sent`·`unconfirmed` → 사진 수.
- 새 명령 `setUsage {consent?, theme?}` → `{consent, installId}`. 빈 객체는 읽기만 한다. 동의를 처음 켜면 설치 ID를 만든다. 동의를 끄면 쌓인 숫자를 지운다. 잠금이 필요 없는 명령이다.
- 전송: `claimHost` 성공 뒤, 동의가 참이면 오늘 전 날짜를 오래된 순으로 `usage/endpoint.txt`의 주소로 보낸다(최대 14일, 30일 넘은 날짜는 버림). `{"ok":true}`를 받은 날만 지운다. 시험 빌드는 네트워크를 쓰지 않는다.
- 시험: 저장 형식, 동의 없을 때 세지 않음, 끄면 지움, 보낼 날짜 고르기, 보낸 날만 지움, 보내는 JSON의 키가 정확히 7.10의 항목뿐임, `setUsage` 매개변수 검사.

### 작업 12: 패널의 사용량 켜고 끄기와 진단의 설치 ID

**파일:** `extension/src/protocol.mjs`, `extension/src/sidepanel.mjs`, `extension/sidepanel.html`, `extension/src/diagnostics.mjs`, 시험

- 연결 뒤 보조 프로그램이 `setUsage`를 알면 지금 테마를 보내고 동의 상태를 받는다. 테마를 바꾸면 다시 보낸다.
- 아래 칩 줄에 `사용량 켬`/`사용량 끔` 칩을 둔다. 누르면 동의를 바꾼다. 연결되지 않았거나 옛 보조 프로그램이면 숨긴다.
- `진단 복사`에 `설치 ID` 줄을 더한다.

### 작업 13: 설치 앱 `Sidechat.app`

**파일:** `installer/Sources/*.swift`(새 폴더), `installer/tests/*.swift`, `tests/test_installer_app.py`

- 확인(설치 위치, macOS 26, Apple Silicon, 한국어, 오전/오후, Chrome, 카카오톡 26.9.x) → 사용량 동의 → Chrome 등록과 확장 폴더 풀기(`~/Library/Application Support/Sidechat/extension`) → 개발자 모드 확장 넣기 안내 → 끝. 메뉴의 `제거…`는 이 앱이 만든 등록과 `Sidechat` 폴더를 지우고, 확장과 권한 항목 지우는 법을 알린 뒤 앱을 휴지통으로 옮긴다.
- 등록 판단은 설계 3단계 규칙을 따른다: 없으면 만들고, 같으면 넘어가고, Sidechat 등록이면 확인 뒤 바꾸고, 그 밖이면 건드리지 않고 멈춘다.
- 판단 함수(지원 범위, 등록, 제거 대상)는 화면과 떼어 시험한다. 시험할 때는 `SIDECHAT_TEST_HOME`으로 홈 폴더를 바꾼다.

### 작업 14: 서명·공증·DMG

**파일:** `scripts/package.py`, `tests/test_package.py`

- `Sidechat.app/Contents/Library/SidechatHost.app`에 보조 프로그램, `Contents/Resources/extension`에 확장을 넣는다. 안쪽부터 Developer ID·강화 런타임·타임스탬프로 서명한다.
- 앱을 공증·스테이플한 뒤 DMG(앱과 `Applications` 바로가기)를 만들어 서명·공증·스테이플한다. 키체인 프로필은 `SIDECHAT_NOTARY_PROFILE`(기본 `ping-notary`).
- 결과는 `build/release/Sidechat-<버전>.dmg`이고 커밋하지 않는다.

### 작업 15: 확인과 문서

- `npm run build`, `npm test`, `spctl`로 DMG와 앱 확인.
- 설치 앱은 시험 홈 폴더로 화면 흐름을 끝까지 눌러 본다. 이 Mac의 실제 Chrome 등록은 바꾸지 않는다. 새 macOS 계정에서의 처음 설치 확인은 사용자 몫이다.
- 사양 12c, 설계 진행 상황, 인수인계, 통신 규격을 맞춘다.

### 2번 단계 결과 (2026-11-03)

- **작업 11~14 끝남.** 보조 프로그램 `setUsage`·사용량 저장·전송(`host/Sources/Usage.swift`), 패널의 `사용량 켬/끔` 칩과 진단의 설치 ID, 설치 앱(`installer/`), `npm run package`(서명·공증·DMG). 버전은 확장과 보조 프로그램 모두 0.1.3이고, 서로의 최소 버전은 0.1.2 그대로다(옛 보조 프로그램이면 칩만 숨는다).
- **확인:** 자동 검사 274개(확장 226, 설치 11, 보조 프로그램 36, 연동 1) 통과. DMG와 앱 모두 공증·스테이플했고 `spctl`이 `Notarized Developer ID`로 받아들였다. 설치 앱은 DMG에서 바로 열면 `설치 위치`에서 멈추고, 시험 홈 폴더(`SIDECHAT_TEST_HOME`)로는 다섯 단계, 기존 Sidechat 등록 바꾸기·그대로 두기, `제거…`, `끝내기`·`닫기`까지 눌러 확인했다. 실제 Chrome·Aside 등록은 바뀌지 않았다.
- **계획과 달라진 결정:** 앱 아이콘은 원본이 128px뿐이라 기본 아이콘을 쓴다. 시스템 메뉴가 한국어로 나오도록 `CFBundleDevelopmentRegion: ko`를 넣었다. 시트가 열린 채로는 종료가 막혀 시트를 먼저 닫고 끝낸다. 창 상태 복원을 끄고 실행할 때 늘 창을 띄운다. 테마를 알리지 않은 날은 기본 테마(`glass`)로 보낸다. 동의가 꺼진 동안에는 숫자를 세지 않는다.
- **남은 것:** 새 macOS 계정에서 DMG로 처음 설치(Gatekeeper, 권한 화면, 카카오톡 꺼짐 안내)는 사용자 몫이다. 실제 2명 설치, 일주일 뒤 사용량 판단, 3번 단계(스토어·Sparkle)는 그 다음이다. 실제 사용량 전송은 동의한 설치에서 다음 날 처음 일어난다.

- **처음 설치 확인(2026-11-03, 이 Mac에서 할 수 있는 만큼):** 사용자가 "처음 설치 확인 너가 해줘"라고 했다. 새 macOS 계정 만들기와 손쉬운 사용 허용은 계정 생성·보안 설정 변경이라 하지 않았다. 대신 웹사이트에서 받은 DMG에 내려받은 표시(quarantine)를 붙여 `spctl`(DMG·앱 모두 `Notarized Developer ID`)과 `syspolicy_check distribution`("ready for distribution")을 통과시켰다. 앱을 끌어다 놓듯 복사하고 빈 시험 홈으로 설치 앱을 끝까지 진행했다. 그 홈의 Chrome 폴더를 쓰는 새 headless Chrome에 풀어 둔 확장을 넣자 고정 ID(0.1.3)로 들어갔고, 설치된 앱 안의 공증본 보조 프로그램과 연결됐다. 권한이 없는 처음 상태라 패널이 "손쉬운 사용 권한이 필요해요…"와 `손쉬운 사용 설정 열기`를 보여 줬다. 확인하지 못한 것: 권한을 허용한 뒤의 첫 연결, 카카오톡이 꺼져 있을 때의 안내, 실제 `⌘K` 사이드 패널(시험용 Chrome 프로필에서는 2026-11-03에 확인).
- **고친 것:** 동의하지 않은 보조 프로그램이 빈 `usage.json`을 남겼다. 바뀐 것이 있을 때만 쓰도록 고쳤다(시험 추가).
- **내려받기 페이지(2026-11-03, 사용자 결정):** 아는 사람이 파일을 직접 받지 않고 웹사이트에서 받게 했다. `npm run publish-beta`가 공증된 DMG와 안내 페이지를 `site/beta-path.txt`의 주소에 올린다. 첫 화면에서 링크하지 않고 `noindex`·`robots.txt`로 검색에서 뺀다. 렌더된 페이지와 DMG는 커밋하지 않는다(`site/beta/`).

### 0.1.4 패널 개선 (2026-11-04)

[패널 개선 계획](panel-improvement-plan.ko.md)을 사용자가 승인했고("전부 진행해 줘") 0.1.4로 구현했다. 목록 머리 정리, `채팅 | 오픈채팅` 토글(사양 7.15), 맨 아래 유지, 보이는 사진만 요청·자동 재시도, 사용량 날짜 KST가 들어갔다. 보조 프로그램과 확장은 함께 올린다(`setChatTab`이 없는 보조 프로그램과는 토글이 꺼질 뿐 연결은 된다). 공증 DMG `Sidechat-0.1.4.dmg`를 만들어 베타 페이지에 올렸다. Apps Script는 받은 시각을 KST 글자로 남기도록 같은 배포의 버전 2로 올렸다(2026-11-04, 주소 그대로).

### 0.1.5 채팅 탭 자동 전환 (2026-11-04)

지인 보고(`LIST_UNAVAILABLE`)를 재현해 원인이 카카오톡의 `친구`·`더보기` 탭임을 확인했다. 사용자 승인으로 사양 7.16과 [계획](pane-switch-plan.ko.md)대로 0.1.5에서 자동으로 채팅 탭으로 바꾼다. 공증 DMG `Sidechat-0.1.5.dmg`를 만들어 베타 페이지에 올렸다(2026-11-04).

### 0.1.6 오픈채팅을 나누지 않은 카카오톡 (2026-11-04)

지인이 채팅 탭에서도 안 된 원인이 오픈채팅을 나누지 않은 카카오톡의 목록 제목임을 이 Mac에서 재현했다. 사용자 결정으로 사양 7.17과 [계획](single-list-plan.ko.md)대로 0.1.6에서 그런 사용자에게 토글 없이 목록 하나를 보여 주고, 진단에 목록 모양과 막힌 곳을 넣었다. 공증 DMG `Sidechat-0.1.6.dmg`를 베타 페이지에 올렸다(2026-11-04).

## B. 승인이나 계정이 필요한 단계 (구현하지 않음)

| 단계 | 할 일 | 필요한 것 |
|---|---|---|
| 0 | 다른 사람 방 하나에서 실제 전송 확인. 2026-11-03 `시험방A` 방에서 끝남(사양 12c) | 끝남 |
| 1 | Chrome 호스트 등록과 동작 확인, 두 창·두 프로필 `HOST_BUSY` 확인. 2026-11-03 시험용 프로필로 확인(사양 12c). 같은 날 평소 Chrome에 등록하고 사용자가 확장을 넣어 `⌘K`까지 확인 | 끝남 |
| 2 | 최소 `Sidechat.app`, 사용량 동의와 전송, 공증, 첫 2명. 2026-11-03 사양 7.10 개정(사용자 위임), 공증 확인(`ping-notary`), 스프레드시트와 받는 웹 앱 배포(`usage/`) | 설치 화면 검토 |
| 3 | 스토어 제출, Sparkle, 개인정보 처리방침 공개. 2026-11-03 처리방침을 `sidechat.youngmin.app/privacy`에 올림 | 등록비 결제, Sparkle 내려받기 승인 |
| 5 | 나머지 3명 | 실제 사용자 |
