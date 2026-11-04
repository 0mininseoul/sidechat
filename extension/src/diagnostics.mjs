// The text behind "진단 복사". The fields are named one by one, so nothing from a conversation can get in.
const UNKNOWN = '확인 불가';
const known = value => value ?? UNKNOWN;
const onOff = value => (value === undefined ? UNKNOWN : value ? '켜짐' : '꺼짐');

const TAB_NAMES = { chats: '채팅', openChats: '오픈채팅' };
const PANE_NAMES = { chatrooms: '채팅', friends: '친구', more: '더보기', unknown: '알 수 없음' };
const LIST_NAMES = { split: '나눔(채팅·오픈채팅)', single: '하나' };
// The host's list check: ok, or the fixed word for where it stopped.
const shapeLine = shape => (shape === 'ok' ? '정상' : shape ?? UNKNOWN);

// Photo results as counts and host codes, so a report can tell a slow KakaoTalk from a capture that cannot work.
function photoLine(photos) {
  const failures = Object.entries(photos?.failures ?? {});
  if (!photos?.ok && !failures.length) return '없음';
  const parts = [`성공 ${photos.ok}`];
  if (failures.length) parts.push(`실패 ${failures.map(([code, count]) => `${code} ${count}`).join(', ')}`);
  if (photos.slowestMs) parts.push(`가장 느림 ${(photos.slowestMs / 1000).toFixed(1)}초`);
  return parts.join(' · ');
}

export function diagnosticText({ extensionVersion, theme, tab = 'chats', connection, rowCount, error, host, installId, photos }) {
  return [
    'Sidechat 진단',
    `확장: ${known(extensionVersion)}`,
    `보조 프로그램: ${known(host?.hostVersion)}`,
    `macOS: ${known(host?.macOS)}`,
    `카카오톡: ${known(host?.kakaoVersion)}`,
    `카카오톡 탭: ${PANE_NAMES[host?.kakaoPane] ?? UNKNOWN}`,
    `채팅 목록: ${LIST_NAMES[host?.kakaoLists] ?? UNKNOWN}`,
    `목록 구조: ${shapeLine(host?.listShape)}`,
    `연결: ${connection}`,
    `테마: ${theme}`,
    `목록: ${TAB_NAMES[tab] ?? UNKNOWN}`,
    `채팅방 수: ${known(rowCount)}`,
    `손쉬운 사용: ${onOff(host?.trusted)}`,
    `화면 기록: ${onOff(host?.captureAllowed)}`,
    `보이는 창: ${known(host?.publicWindows)}`,
    `전체 창: ${known(host?.serverWindows)}`,
    `설치 ID: ${installId ?? '없음'}`,
    `사진: ${photoLine(photos)}`,
    `오류: ${error ?? '없음'}`,
  ].join('\n');
}
