# 카카오톡 채팅 탭 자동 전환 계획 (0.1.5)

> 상태: **승인됨(2026-11-04, 사용자 "승인, 진행해 줘").** 사양은 [room-access-spec.ko.md](room-access-spec.ko.md) 7.16이다. 지인의 `LIST_UNAVAILABLE` 보고를 이 Mac에서 재현했고(카카오톡이 `친구`·`더보기` 탭일 때), 사용자가 "어느 탭에 있든 알아서 채팅 탭으로" 바꾸기를 요청했다.

## 1. 바꾸는 것

| 순서 | 할 일 | 파일 | 확인 |
|---|---|---|---|
| A | 탭 판단: 목록 창 바로 아래의 요소(역할, 식별자, 글자)로 `chatrooms`·`friends`·`more`·`unknown`을 가리는 순수 함수 `kakaoPane` | `host/Sources/ChatTabs.swift` | 세 탭과 잠금·로그인 같은 모르는 화면의 합성 구조 시험 |
| B | 전환: `ChatTabs`에 `ensureChatrooms()`를 넣는다. `showWanted`가 패널의 목록 선택과 상관없이 먼저 부른다. 사용자가 카카오톡에 있으면 `KAKAO_OTHER_PANE`, 아니면 `chatrooms`를 누르고 1.5초 동안 30ms마다 탭을 본다. 누르기 결과 코드는 보지 않는다. | `ChatTabs.swift`, `ChatList.swift` | 가짜 카카오톡 시험: 친구·더보기에서 한 번 누르고 읽음, 카카오톡이 맨 앞이면 안 누름, 모르는 화면은 안 누름, 누르기가 오류여도 탭이 바뀌면 성공, 안 바뀌면 `KAKAO_OTHER_PANE` |
| C | 되돌리기: 처음 바꾸기 전의 탭을 기억했다가 `putBack`에서 목록 다음에 되돌린다. Sidechat이 바꾼 채팅 탭이 그대로이고 카카오톡이 맨 앞이 아닐 때만. | `ChatTabs.swift`, `main.swift`(`finish`는 이미 `selectTab(nil)`을 부른다) | 놓으면 친구 탭으로 돌아옴, 사용자가 직접 바꾼 탭은 둠, 패널이 목록을 고르지 않았어도 연결이 끝나면 되돌림 |
| D | 오류 `KAKAO_OTHER_PANE`(보조 프로그램, 통신 규격, 패널 안내) | `Protocol.swift`, `protocol/contract.md`, `extension/src/errors.mjs` | errors·protocol 시험의 코드 목록 |
| E | 진단에 `kakaoPane` 추가, 패널은 `카카오톡 탭: …`으로 보인다 | `Diagnostics.swift`, `extension/src/diagnostics.mjs` | diagnostics 시험 |
| F | 0.1.5로 올리고 공증 DMG를 만들어 베타 페이지에 올린다 | `package.json`, `extension/manifest.json`, `host/GeneratedOrigin.swift` 생성 | `npm test`, `npm run package`, `npm run publish-beta` |

`minExtensionVersion`과 `MIN_HOST_VERSION`은 0.1.2 그대로 둔다. 옛 패널(0.1.4 이하)은 새 오류 코드를 모르는 오류로 보여 줄 뿐 연결은 된다.

## 2. 실제 확인 (이 Mac)

- 시작 전에 맨 앞 앱이 카카오톡이 아니고 Aside 패널의 보조 프로그램이 돌지 않는지 본다.
- 카카오톡을 뒤에서 `친구` 탭으로 바꾼 뒤 워크트리 빌드의 보조 프로그램으로 목록을 읽는다. 기대: 읽기 성공(개수만 출력), 카카오톡은 채팅 탭, 맨 앞 앱 그대로.
- 연결을 끊으면 `친구` 탭으로 돌아오는지 본다. `더보기`도 같은 순서로 본다.
- 끝나면 카카오톡을 채팅 탭의 `채팅` 목록(1,978행)으로 되돌리고 행 수로 확인한다.
- 방은 열지 않는다. 출력은 개수, 코드, 참·거짓만 남긴다.

## 3. 확인하지 못하는 것

- macOS 27(지인 Mac)에서의 동작. 0.1.5를 지인이 받아 진단 복사를 다시 보내 주면 `카카오톡 탭` 줄로 원인과 결과를 확인할 수 있다.
- 잠금·로그인 화면의 구조. 이 Mac의 카카오톡을 잠그거나 로그아웃하지 않는다. 그 화면은 `unknown`으로 보고 건드리지 않는다.
- 영어 화면의 카카오톡(7.15와 같이 대상 아님).

## 4. 결과 (2026-11-04)

- A~E 구현. 합성 시험: 탭 판단 8개, 전환·되돌리기 16개(친구·더보기, 카카오톡이 맨 앞, 늦게 바뀌는 탭, 끝내 안 바뀌는 탭, 모르는 화면, 목록 다음 탭 순서로 되돌리기, 사용자가 바꾼 탭은 둠). `npm test` 290개 통과(패널 237, 설치 15, 보조 프로그램 37, 연동 1).
- 2절 실제 확인 통과: 결과는 사양 7.16의 "구현 결과".
- F 배포: `npm run package`로 `Sidechat-0.1.5.dmg`(737,409바이트)를 만들어 공증·스테이플했고 `spctl`이 `Notarized Developer ID`로 받았다. `npm run publish-beta`로 베타 페이지에 올렸고, 페이지가 0.1.5 DMG를 가리키며 같은 크기로 내려받아지는 것을 확인했다.

## 5. 순서

A~E를 구현하고 `npm run build`, `npm test`를 통과시킨 뒤 2절을 확인한다. 그다음 F로 0.1.5 DMG를 올린다. 커밋과 main 병합은 사용자 요청이 있을 때 한다.
