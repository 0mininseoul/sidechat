# 오픈채팅을 나누지 않은 카카오톡 지원 계획 (0.1.6)

> 상태: **사용자 결정(2026-11-04)으로 진행.** 사양은 [room-access-spec.ko.md](room-access-spec.ko.md) 7.17이다. 지인이 카카오톡 채팅 탭에서도 `LIST_UNAVAILABLE`이었다. 사용자가 이 Mac의 카카오톡 설정에서 오픈채팅 분리를 잠깐 꺼 주어 구조를 재고 같은 오류를 재현했다. 사용자 결정: 나누지 않은 사용자에게는 토글 없이 목록 하나를 보여 주고, 필요하면 진단을 넣는다.

## 1. 바꾸는 것

| 순서 | 할 일 | 파일 | 확인 |
|---|---|---|---|
| A | 목록 제목: `채팅` 버튼이나 값이 `채팅`인 글 중 정확히 하나. 막힌 곳을 고정 코드로 돌려주는 `visibleListShape`, 기존 `discoverVisibleList`는 그 위에서 `LIST_UNAVAILABLE` | `ChatParser.swift`, `VisibleReader.swift`(직속 글의 값은 `채팅`·`Chats`일 때만 남김) | 하나 목록 선택, 두 제목이 같이 있으면 거절, 막힌 곳별 코드 |
| B | 채팅 탭 모양 `chatLists`(`split`·`single`·모름), 7.16 채팅 탭 판단에 사용 | `ChatTabs.swift` | 두 모양 모두 채팅 탭, 반쪽 모양은 모름 |
| C | `single`이면 목록 버튼을 누르지 않음, `tab`은 `null`, 놓을 때 탭만 되돌림. 목록 버튼 확인 실패는 읽기를 막지 않음 | `ChatTabs.swift` | 가짜 카카오톡: 하나 목록에서 누르기 0, 친구 탭에서 시작해도 읽고 되돌림, 버튼이 모자라도 읽기 계속 |
| D | 명령 `getChatLists` | `Protocol.swift`, `main.swift`, `protocol/contract.md`, `extension/src/protocol.mjs` | 보조 프로그램·패널 통신 시험, 명령 수 |
| E | 패널: 모양을 묻고 `single`이면 토글 숨김, 목록 고르기 안 함 | `model.mjs`, `sidepanel.mjs` | 모델 시험: 숨김, `setChatTab` 안 보냄, 저장된 선택 보존, 모름이면 읽기 뒤 다시 물음 |
| F | 진단 `kakaoLists`·`listShape`와 패널 두 줄 | `Diagnostics.swift`, `diagnostics.mjs`, `protocol.mjs` | 진단 시험 |
| G | 0.1.6, 공증 DMG, 베타 페이지 | 버전 파일 | `npm test`, `npm run package`, `npm run publish-beta` |

## 2. 실제 확인 (이 Mac, 오픈채팅 분리를 끈 동안)

- 보조 프로그램으로 `getChatLists`(`single`), 목록 읽기(성공, 개수만), 진단(`single`, `ok`)을 본다.
- 친구 탭에서 시작해 읽고, 끝나면 친구 탭으로 돌아오는지 본다.
- 패널처럼 `setChatTab` `chats`를 보내도 누르지 않고 `tab: null`로 읽히는지 본다.
- 끝나면 카카오톡을 채팅 탭으로 두고, 사용자에게 오픈채팅 분리를 다시 켜 달라고 한다. 켠 뒤 나눔 모양에서도 읽기와 `getChatLists`(`split`)를 본다.
- 방은 열지 않는다. 출력은 개수, 코드, 참·거짓만 남긴다.

## 3. 결과 (2026-11-04)

- A~F 구현. 시험: 목록 찾기(글 제목, 두 제목 동시 거절, 막힌 곳 코드 6개), 채팅 탭 모양 4개, 한 목록·친구 탭·버튼 누르기 실패 9개, 보조 프로그램 통신(`getChatLists` 인자 거절), 패널 모델 3개(숨김, 나눔 유지, 모르면 다시 묻고 나눔으로 돌아오면 고른 목록 복원), 통신 검사, 진단. `npm test` 296개 통과(패널 241, 설치 15, 보조 프로그램 38, 연동 1).
- 2절 실제 확인: 분리를 끈 동안과 다시 켠 뒤 모두 통과(사양 7.17의 "구현 결과").
- G 배포: `Sidechat-0.1.6.dmg`(744,929바이트) 공증·스테이플, `spctl` `Notarized Developer ID`. 베타 페이지가 같은 크기로 내준다.

## 4. 확인하지 못하는 것

- macOS 27(지인 Mac). 0.1.6 설치 뒤 `진단 복사`의 `채팅 목록`·`목록 구조` 줄로 확인한다.
- 실제 패널에서 토글이 사라지는 모습은 가상 화면과 모델 시험으로 본다(Aside 패널은 사용자가 쓰는 중일 수 있다).
