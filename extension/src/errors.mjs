// What each error code means to the person at the panel and what they can do next. Text from the host is never shown.
const RECONNECT = 'reconnect';
const FALLBACK = '보조 프로그램의 응답을 처리하지 못했어요. 연결 상태를 확인해 주세요.';

const HELP = {
  CONNECT_FAILED: ['보조 프로그램에 연결할 수 없어요. 설치 상태를 확인한 뒤 다시 연결해 주세요.', RECONNECT],
  HOST_MISSING: ['보조 프로그램이 설치돼 있지 않아요. 초대 때 받은 설치 파일로 설치한 뒤 다시 연결해 주세요.', RECONNECT],
  HOST_FORBIDDEN: ['이 확장은 보조 프로그램을 쓸 수 없어요. 보조 프로그램을 다시 설치해 주세요.', RECONNECT],
  HOST_UPDATE_NEEDED: ['보조 프로그램이 오래됐어요. 새 버전을 설치해 주세요.', RECONNECT],
  HOST_BUSY: ['다른 창에서 사용 중이에요. 다 쓴 뒤 다시 연결해 주세요.', RECONNECT],
  DISCONNECTED: ['보조 프로그램과의 연결이 끊겼어요. 다시 연결해 주세요.', RECONNECT],
  TIMEOUT: ['응답 시간이 초과되어 연결을 종료했어요. 다시 연결해 주세요.', RECONNECT],
  INVALID_RESPONSE: ['응답 형식을 확인할 수 없어 연결을 종료했어요.', RECONNECT],
  AX_NOT_TRUSTED: ['손쉬운 사용 권한이 필요해요. 시스템 설정에서 Sidechat 보조 앱을 켠 뒤 다시 연결해 주세요.', 'accessibility'],
  ORIGIN_DENIED: ['이 확장의 연결이 허용되지 않았어요. 설치 정보를 확인해 주세요.'],
  REQUEST_LIMIT: ['요청 한도에 도달했어요. 연결을 끊은 뒤 다시 연결해 주세요.'],
  KAKAO_NOT_RUNNING: ['카카오톡이 꺼져 있어요. 카카오톡을 켜면 바로 이어져요.'],
  KAKAO_AMBIGUOUS: ['카카오톡을 하나로 확인할 수 없어 멈췄어요.'],
  WINDOW_UNAVAILABLE: ['카카오톡 채팅 목록 창을 찾지 못했어요. 창을 닫거나 최소화했다면 다시 열어 주세요. 그래도 안 되면 카카오톡을 모든 데스크탑에 지정하거나 브라우저와 같은 데스크탑으로 옮겨 주세요.'],
  KAKAO_FULL_SCREEN: ['전체 화면에서 카카오톡 창을 찾지 못했어요. 카카오톡 창이 열려 있는지 확인해 주세요.'],
  LIST_UNAVAILABLE: ['카카오톡 창에서 채팅 목록을 찾지 못했어요. 로그인돼 있고 잠겨 있지 않은지 확인해 주세요.'],
  KAKAO_OTHER_PANE: ['카카오톡이 친구나 더보기 탭에 있어요. 카카오톡에서 나오면 채팅 탭으로 바꿔 읽어요.'],
  STRUCTURE_UNEXPECTED: ['카카오톡 화면 구조를 확인할 수 없어 멈췄어요.'],
  AX_TIMEOUT: ['카카오톡 화면을 읽는 시간이 초과됐어요.'],
  RESPONSE_TOO_LARGE: ['목록이 표시 가능한 크기를 넘었어요.'],
  ROOM_CHANGED: ['목록이 바뀌었어요. 다시 눌러 주세요.'],
  ROOM_AMBIGUOUS: ['같은 이름의 방이 여러 개라 열지 않았어요. 카카오톡에서 열어 주세요.'],
  ROOM_LIST_PENDING: ['같은 이름의 방이 있는지 확인하고 있어요. 목록을 다 읽은 뒤 다시 눌러 주세요.'],
  ROOM_MISMATCH: ['열었던 방과 창이 달라 보내지 않았어요. 목록에서 다시 열어 주세요.'],
  ROOM_UNAVAILABLE: ['카카오톡 방 창을 찾을 수 없어요. 목록에서 다시 열어 주세요.'],
  ROOM_TOKEN_INVALID: ['방 연결이 끝났어요. 목록에서 다시 열어 주세요.'],
  TIME_FORMAT_UNSUPPORTED: ['이 시각 표시는 아직 지원하지 않아요. 시스템 설정에서 24시간제를 끄면 쓸 수 있어요.'],
  CAPTURE_DENIED: ['사진을 보려면 화면 기록 권한이 필요해요.'],
  FOCUS_GUARD: ['카카오톡이 앞으로 나와서 동작을 멈췄어요.'],
  KAKAO_INPUT_FOCUSED: ['카카오톡 입력창에 포커스가 있어 방을 열지 않았어요. 카카오톡 채팅 목록을 한 번 눌러 주세요.'],
  SEND_BUSY: ['앞 메시지를 보내는 중이에요.'],
  PHOTO_INVALID: ['보낼 수 없는 사진이에요.'],
  PHOTO_TOO_LARGE: ['사진이 너무 커요. 한 장에 20MB까지 보낼 수 있어요.'],
  REQUEST_TOO_LARGE: ['보낼 내용이 너무 커요.'],
};

export function errorHelp(code, { store = false } = {}) {
  if (code === 'EXTENSION_UPDATE_NEEDED') return { text: store ? '확장이 오래됐어요. 확장 업데이트를 기다려 주세요.' : '확장이 오래됐어요. 확장 관리 화면에서 다시 불러와 주세요.', action: null };
  const [text, action = null] = HELP[code] ?? [FALLBACK];
  return { text, action };
}
