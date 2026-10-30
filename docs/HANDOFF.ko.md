# 다음 AI를 위한 인수인계

2026-10-28 · 2026-10-29 범위 변경 반영 · 기준 저장소: `/Users/youngminpark/Desktop/개발/sidechat`

**먼저 `AGENTS.md`를 읽는다.** 현재 코드는 개인용 읽기 전용 시험판이다. 2026-10-29 사용자는 출시 앱에서 방 진입·메시지 읽기·전송을 목표로 정했다. 범위는 `AGENTS.md`의 「제품 범위」를 따른다. 사용자는 짧은 한국어 설명과 증거에 근거한 상태 보고를 선호한다.

## 현재 확인한 범위

- Aside 1.0.1022.1·카카오톡 26.9.0, 이 Mac의 u0 우측 사이드바에서 보이는 목록 13개 수신·표시를 확인했다. 이전 검사에서 같은 호스트 응답과 화면의 이름·미리보기·시각·안 읽은 수 일치, 연결 해제 후 데이터 삭제를 확인했다. 대화 내용은 검사 출력에 포함하지 않았다.
- 사용자가 실제 ⌘K 열기·닫기를 확인했다. Aside Light → Dark → Light 변경 시 새로고침 없이 색상 전환을 확인했다.
- 최근 전체 자동 검사 78개가 통과했다. 화면·연결50, 설치3, 호스트24, 언어 간 연결1이며 합성 파서 검사109개를 포함한다. 합성 검사 통과와 실제 기기 결과를 혼동하지 않는다.
- 이번 사용자 요청으로 u0 Sidechat을 실제 목록 모드·연결됨·13개·오류 없음·입력/전송 비활성 상태로 열어두었다. 이는 당시 상태이며 다음 작업 때도 같다고 가정하지 않는다. 상태 확인을 위해 실제 내용을 캡처하지 않는다.
- u1/u2는 사용자가 나중에 설치하기로 했다. 프로필별 확장·단축키는 별도이고, 같은 Mac 사용자의 보조 프로그램 등록은 공유된다.
- 전체 대화 본문·작성/전송·백그라운드 갱신·Windows·다른 기기/버전·Aside AI 패널과 동시 표시·공개 배포는 아직 구현하지 않았다.
- 2026-10-29 실시간 목록 갱신을 구현했다. 연결된 동안 2초마다 보이는 목록을 다시 읽고, 패널이 화면에 없으면 멈춘다. 보조 프로그램의 요청 상한은 연결당 총 64회에서 1분당 64회로 바꿨다. 합성 검사만 통과했고 실제 기기에서는 검증하지 않았다.
- 새 사이드바 UI 시안 `mockups/sidebar-aside.html`을 사용자가 검토 중이다. 채팅방 썸네일·프로필 사진은 표시하지 않기로 했다.

## 구조와 주요 파일

`Aside 확장 → Native Messaging → Swift 호스트 → 공개 macOS 접근성 읽기`

| 경로 | 역할 |
| --- | --- |
| `extension/manifest.json`, `extension/sidepanel.html` | 최소 권한·우측 패널·비활성 입력창 |
| `extension/src/sidepanel.mjs`, `sidepanel.css` | Aside Chat을 참고한 자체 UI·색상 모드 |
| `extension/src/bridge.mjs`, `model.mjs` | 응답 검증·수명 관리·명시적 실제 읽기·로컬 선택 |
| `host/Sources/VisibleReader.swift` | 실행 중인 공식 앱과 지원 창·목록 식별, `AXVisibleRows`만 읽기 |
| `host/Sources/ChatParser.swift` | 의미 기반/관찰된26.9 구조 파서·필드/응답 상한 |
| `host/Sources/Protocol.swift`, `main.swift` | 허용 명령·프레임·고정 오류·호스트 진입점 |
| `protocol/contract.md` | 버전1 통신 규격 |
| `scripts/`, `extension/tests/`, `host/tests/`, `tests/` | 빌드·등록·가상 화면·합성/연결 검사 |

외부 npm 의존성이 없는 JavaScript ES 모듈과 Swift다. 허용 명령은 `hello`, `getMockChats`, `getVisibleChats`뿐이다. 연결만으로 실제 데이터를 읽지 않으며 **보이는 목록 읽기**에서만 요청한다. 구조가 바뀌면 오류로 중단한다. 누락된 안 읽음 수는 `null`이며 0으로 추측하지 않는다. 보조 숫자 필드는 버리고 합쳐진 제목을 추측해 나누지 않는다.

## 실행과 확인 순서

macOS·Node.js·Python 3·Swift 컴파일러가 필요하다. 새 체크아웃의 순서:

```sh
npm run build
npm test
npm run preview
```

미리보기는 `http://127.0.0.1:41733/sidepanel.html`의 가상 UI다. 실제 연결은 확장 안에서만 가능하다. 실제 읽기는 별도 사용자 요청이 있을 때만, 내용을 반환하지 않는 개수·상태 확인으로 검증한다. 테스트를 위해 방에 들어갈 필요가 없다.

## 경로와 고정 식별자

- 이전 작업 경로 `/Users/youngminpark/Documents/Codex/2026-10-14/new-chat-3/work/kakao-aside-poc`는 이 저장소를 가리키는 심볼릭 링크다. 소스 사본 두 개가 아니다. 현재 u0 확장과 호스트 등록이 이 별칭을 사용하므로 임의로 삭제하지 않는다.
- 이름 변경 전 등록: `~/Library/Application Support/Aside/NativeMessagingHosts/com.roomside.readonly.json`. 2026-10-30 이름 변경 후에는 `com.sidechat.host.json` 등록이 필요하다. 등록은 실행 직전에 사용자 확인을 받고, 기존 파일은 지우지 않는다. 새 기기에서는 빌드 후 `npm run register-host`를 사용하며 다른 등록을 덮어쓰지 않는다.
- 확장 ID: `laoedijibnkgoonhaalkmpgleabchfmh`(유지); 호스트: `com.sidechat.host`; 번들 ID: `com.sidechat.host`; 보조 앱: `build/SidechatHost.app`.
- 앱 이름은 Sidechat이다. 2026-10-30 내부 파일명·클래스명·식별자를 `Roomside`에서 Sidechat으로 바꿨다. `build/identity.json`의 키는 공개 키이며 새 체크아웃 재현에 필요하다. 다른 `build/` 산출물은 추적하지 않는다.

## 이미 겪은 문제

- 폴더 이전 직후 Swift의 기존 모듈 캐시가 예전 절대 경로를 참조해 컴파일이 충돌했다. `host/.build/module-cache`와 `build/module-cache`를 삭제하지 않고 각각 `.before-relocation-20261028` 접미사로 보존한 뒤 새 캐시를 만들었다. 이 생성물은 Git에서 제외한다.
- 브라우저 타이머를 클래스 메서드처럼 호출하면 수신 객체 오류가 발생한다. `bridge.mjs`의 전역 타이머 래퍼와 회귀 검사를 유지한다.
- 브라우저 자동화의 `Meta+k`는 네이티브 확장 단축키 검증이 아니다. 실제 키 동작은 사용자가 확인했다.
- macOS 접근성 권한을 켠 뒤 기존 보조 프로세스는 계속 거부할 수 있었다. Sidechat **연결 해제 → 연결** 후 성공했다. 권한을 자동으로 켜지 않는다.
- 실제26.9 행은 의미 없는 식별자와 텍스트 영역을 쓴다. 관찰한 문맥·역할·위치만 지원하고, 사용하지 않는 접근성 속성을 무작정 읽거나 전역 오류를 무시하지 않는다.
- 설치 한 번으로 기존 모든 Aside 프로필에 확장을 자동 활성화하는 지원은 확인하지 못했다. 새 프로필 생성 시 확장 복사는 별도 기능이며 개발용 Sidechat 복사 성공은 미검증이다.

다음 작업은 새 사용자 요청을 기준으로 정한다. 메시지 전송·방 열기 등 공식 앱 조작과 배포는 승인된 사양 없이 구현하지 않는다. 배포 관련 판단은 [법률·약관 검토](legal-review.ko.md)를 확인한다.

검증한 개발 도구: v24.13.1, Python 3.15.0, Apple Swift version 6.3.3 (swiftlang-6.3.3.1.3 clang-2100.1.1.101).

저장소 이전 재현 검사: 소스 커밋 `3bfb8fa`를 캐시·바이너리 없는 새 체크아웃으로 꺼내 빌드와 전체 검사 71개가 통과했고 추적 파일은 깨끗했다. 생성물·개인 데이터는 커밋하지 않았고 원격 저장소 생성·푸시는 수행하지 않았다. 이전 후 기존 경로 별칭을 통한 u0 실제 목록 연결도 다시 확인했다.
