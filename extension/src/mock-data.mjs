// These conversations are invented examples, never captured from an account.
const examples = [
  { id: 'mock-1', title: '프로젝트 샘플', preview: '좋아요. 내일 이어서 정리해요.', time: '오후 2:42', unreadCount: 2, isSelf: false },
  { id: 'mock-2', title: '나에게 메모', preview: '이번 주에 읽을 책 목록 적어두기', time: '오후 1:18', unreadCount: 0, isSelf: true },
  { id: 'mock-3', title: '주말 산책', preview: '토요일 아침에 공원에서 만나요.', time: '오전 10:30', unreadCount: 1, isSelf: false },
];
const openExamples = [
  { id: 'mock-4', title: '샘플 독서 모임', preview: '이번 달 책은 투표로 정해요.', time: '오후 3:05', unreadCount: 12, isSelf: false },
  { id: 'mock-5', title: '샘플 동네 정보방', preview: '주말 장터 안내를 올려 둘게요.', time: '어제', unreadCount: 0, isSelf: false },
];

const conversations = {
  'mock-1': [
    { sender: '샘플 동료', text: '새 화면의 첫 번째 샘플을 준비했어요.', time: '오후 2:38', mine: false },
    { sender: '나', text: '목록과 대화가 한눈에 보여서 편하네요.', time: '오후 2:40', mine: true },
    { sender: '샘플 동료', text: '좋아요. 내일 이어서 정리해요.', time: '오후 2:42', mine: false },
  ],
  'mock-2': [
    { sender: '나', text: '떠오른 생각은 여기에 짧게 남겨두기.', time: '오후 1:15', mine: true },
    { sender: '나', text: '이번 주에 읽을 책 목록 적어두기', time: '오후 1:18', mine: true },
  ],
  'mock-3': [
    { sender: '샘플 친구', text: '이번 주말에는 가볍게 걸을까요?', time: '오전 10:25', mine: false },
    { sender: '나', text: '좋아요. 따뜻한 차도 챙겨 갈게요.', time: '오전 10:28', mine: true },
    { sender: '샘플 친구', text: '토요일 아침에 공원에서 만나요.', time: '오전 10:30', mine: false },
  ],
};

export function offlineMockChats(tab = 'chats') { return (tab === 'openChats' ? openExamples : examples).map(chat => ({ ...chat })); }
export function mockConversation(id) { return (conversations[id] || []).map(message => ({ ...message })); }
