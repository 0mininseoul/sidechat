# Sidechat 프로필별 설치 안내

2026-10-28 갱신: **u0는 설치 완료**이며 사용자가 실제 **⌘K 열기·닫기**를 확인했습니다. **u1/u2는 사용자의 ‘나중에 설치’ 선택에 따라 미설치·검증 보류**입니다. 이 안내 작성 중에는 설치나 설정을 변경하지 않았습니다.

이 Mac의 보조 프로그램은 사용자 단위로 한 번 등록되어 공유됩니다. 확장과 단축키는 프로필마다 따로 설치·확인해야 합니다. [Chrome 프로필 안내](https://support.google.com/chrome/answer/2364824?hl=en), [Native Messaging 구조](https://developer.chrome.com/docs/extensions/develop/concepts/native-messaging)

나중에 u1/u2에 설치할 때:

1. Aside에서 설치할 프로필로 전환하고 `chrome://extensions/`를 엽니다.
2. 개발자 모드를 켜고 **압축해제된 확장 프로그램 로드**를 선택합니다.
3. 사용자가 기본 폴더 선택 창에서 `/Users/youngminpark/Desktop/개발/sidechat/extension` 폴더를 직접 선택합니다.
4. Sidechat을 열어 연결 상태를 확인합니다. 이 Mac의 기존 호스트 등록을 다시 할 필요는 없습니다.
5. `chrome://extensions/shortcuts`에서 해당 프로필의 ⌘K 등록·충돌을 확인하고, 실제로 두 번 눌러 열기·닫기를 확인합니다. 다른 프로필에도 1~5를 반복합니다.

**설치 한 번으로 기존·미래 모든 프로필에 자동 적용되지는 않습니다.** Aside **v1.0.1022.1의 Profiles v2**는 새 프로필을 만들 때 다른 프로필의 확장을 한 번 복사하는 기능을 제공합니다. 복사 후에는 독립적으로 유지됩니다. 현재 개발용 확장의 복사 동작은 검증하지 않았으며 기존 u1/u2 자동 설치 기능으로도 보장하지 않습니다. [Aside 공식 변경 기록](https://docs.aside.com/changelog/native#profiles-v2)

현재 결과물은 **빌드 ZIP·압축해제 확장 시험판**입니다. 보조 앱은 임시 서명 상태이고 공증·스토어 공개는 하지 않았습니다. 향후 일반 배포는 **서명·공증한 보조 앱 1회 설치 + 사용할 프로필마다 스토어 확장 설치·동의**를 권장합니다. macOS의 공식 외부 설치 방식도 사용자 활성화 승인이 필요합니다. [Chrome 설치·승인 안내](https://support.google.com/chrome/answer/2664769?hl=en), [공식 외부 설치 방식](https://developer.chrome.com/docs/extensions/how-to/distribute/install-extensions)
