// The text behind "진단 복사". The fields are named one by one, so nothing from a conversation can get in.
const UNKNOWN = '확인 불가';
const known = value => value ?? UNKNOWN;
const onOff = value => (value === undefined ? UNKNOWN : value ? '켜짐' : '꺼짐');

export function diagnosticText({ extensionVersion, theme, connection, rowCount, error, host, installId }) {
  return [
    'Sidechat 진단',
    `확장: ${known(extensionVersion)}`,
    `보조 프로그램: ${known(host?.hostVersion)}`,
    `macOS: ${known(host?.macOS)}`,
    `카카오톡: ${known(host?.kakaoVersion)}`,
    `연결: ${connection}`,
    `테마: ${theme}`,
    `채팅방 수: ${known(rowCount)}`,
    `손쉬운 사용: ${onOff(host?.trusted)}`,
    `화면 기록: ${onOff(host?.captureAllowed)}`,
    `보이는 창: ${known(host?.publicWindows)}`,
    `전체 창: ${known(host?.serverWindows)}`,
    `설치 ID: ${installId ?? '없음'}`,
    `오류: ${error ?? '없음'}`,
  ].join('\n');
}
