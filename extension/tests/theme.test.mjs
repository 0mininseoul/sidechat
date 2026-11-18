import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { readTheme, saveTheme } from '../src/theme.mjs';
import { clock, renderTerminal, terminalLines } from '../src/terminal-view.mjs';

function fakeDom() {
  const node = tag => {
    const self = {
      tag, className: '', textContent: '', style: {}, children: [], listeners: {}, dataset: {},
      append(...items) { self.children.push(...items); },
      replaceChildren(...items) { self.children = items; },
      addEventListener(name, listener) { self.listeners[name] = listener; },
      setAttribute() {},
      click() { self.listeners.click?.({ preventDefault() {} }); },
    };
    return self;
  };
  globalThis.document = { createElement: node, createTextNode: text => ({ tag: '#text', textContent: text, children: [] }) };
  return node;
}

const words = node => [node.textContent ?? '', ...(node.children ?? []).map(words)].join('');
const find = (node, test) => (test(node) ? node : (node.children ?? []).map(child => find(child, test)).find(Boolean));
const message = (extra = {}) => ({ kind: 'text', mine: false, sender: '합성', time: '오후 1:05', text: '안녕', unreadCount: 0, imageId: null, itemId: null, width: null, height: null, urls: [], images: [], ...extra });
const room = (messages, extra = {}) => ({ messages, images: {}, previews: {}, dates: {}, firstUnreadIndex: -1, outbox: [], loading: false, ...extra });
const handlers = () => {
  const calls = [];
  return { calls, onImage: id => calls.push(['image', id]), onShow: id => calls.push(['show', id]), onOpenLink: url => calls.push(['link', url]), onDate() {}, onPreview: url => calls.push(['preview', url]), onChange: () => calls.push(['change']) };
};

test('the theme is glass unless terminal was chosen', () => {
  const stored = new Map();
  const storage = { getItem: key => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, value) };
  assert.equal(readTheme(storage), 'glass');
  saveTheme(storage, 'terminal');
  assert.equal(readTheme(storage), 'terminal');
  saveTheme(storage, 'glass');
  assert.equal(readTheme(storage), 'glass');
  stored.set('sidechat.theme', 'neon');
  assert.equal(readTheme(storage), 'glass');
  const blocked = () => { throw new Error('blocked'); };
  assert.equal(readTheme({ getItem: blocked }), 'glass');
  assert.doesNotThrow(() => saveTheme({ setItem: blocked }, 'terminal'));
});

test('KakaoTalk times read as a 24-hour clock', () => {
  assert.equal(clock('오후 1:05'), '13:05');
  assert.equal(clock('오전 9:05'), '09:05');
  assert.equal(clock('오전 12:10'), '00:10');
  // A Mac set to 24-hour time shows KakaoTalk's times that way already.
  assert.equal(clock('14:05'), '14:05');
  assert.equal(clock('9:05'), '09:05');
  assert.equal(clock('오후 12:43'), '12:43');
  assert.equal(clock(null), '--:--');
  assert.equal(clock('어제'), '--:--');
});

test('a message with no time of its own takes the one its sender shows next', () => {
  const lines = terminalLines([
    message({ time: null, text: '첫째' }),
    message({ time: '오후 1:05', text: '둘째' }),
    message({ time: null, sender: '다른 사람' }),
    message({ time: null, mine: true, sender: null }),
    message({ time: '오후 2:00', mine: true, sender: null }),
  ]);
  assert.deepEqual(lines.map(line => line.clock), ['13:05', '13:05', '--:--', '14:00', '14:00']);
  assert.deepEqual(lines.map(line => line.who), ['합성', '합성', '다른 사람', '나', '나']);
});

test('a text message is one line with its time and name', () => {
  fakeDom();
  const container = document.createElement('div');
  renderTerminal(container, room([message()]), handlers(), new Set());
  assert.equal(words(container), '[13:05] 합성: 안녕');
});

test('nothing is captured until [사진] is pressed', () => {
  fakeDom();
  const container = document.createElement('div');
  const opened = new Set();
  const calls = handlers();
  const photo = message({ kind: 'photo', text: null, imageId: 'image-1', itemId: 'item-1' });
  renderTerminal(container, room([photo]), calls, opened);
  assert.deepEqual(calls.calls, []);
  assert.match(words(container), /\[사진\]/);
  find(container, node => node.tag === 'button' && node.textContent === '[사진]').click();
  assert.deepEqual(calls.calls, [['change']]);
  assert.ok(opened.has('image-1'));
  renderTerminal(container, room([photo]), calls, opened);
  assert.deepEqual(calls.calls.at(-1), ['image', 'image-1']);
});

test('a photo already read is drawn after pressing, and pressing again folds it away', () => {
  fakeDom();
  const container = document.createElement('div');
  const opened = new Set(['image-1']);
  const photo = message({ kind: 'photo', text: null, imageId: 'image-1', itemId: 'item-1' });
  const ready = room([photo], { images: { 'image-1': { status: 'ready', url: 'data:image/jpeg;base64,AA==' } } });
  renderTerminal(container, ready, handlers(), opened);
  assert.ok(find(container, node => node.tag === 'img'));
  find(container, node => node.tag === 'button' && node.textContent === '[사진]').click();
  assert.equal(opened.size, 0);
  renderTerminal(container, ready, handlers(), opened);
  assert.equal(find(container, node => node.tag === 'img'), undefined);
});

test('a bundle of photos counts them, and a link preview is never fetched', () => {
  fakeDom();
  const container = document.createElement('div');
  const calls = handlers();
  const images = [{ imageId: 'a', x: 0, y: 0, width: 10, height: 10 }, { imageId: 'b', x: 10, y: 0, width: 10, height: 10 }];
  renderTerminal(container, room([message({ kind: 'photo', text: null, images, width: 20, height: 10 }), message({ text: 'https://a.example/', urls: ['https://a.example/'] })]), calls, new Set());
  assert.match(words(container), /\[사진 2장\]/);
  assert.equal(calls.calls.length, 0);
});

test('other kinds of message stay plain labels', () => {
  fakeDom();
  const container = document.createElement('div');
  renderTerminal(container, room([
    message({ kind: 'date', text: '2026년 11월 2일', time: null }),
    message({ kind: 'system', text: '합성님이 들어왔습니다.', time: null }),
    message({ kind: 'video', text: null, imageId: 'video-1' }),
    message({ kind: 'file', text: '합성.pdf' }),
    message({ kind: 'emoticon', text: null, itemId: 'item-1' }),
    message({ kind: 'unknown', text: null }),
  ], { firstUnreadIndex: 2 }), handlers(), new Set());
  const text = words(container);
  for (const part of ['2026년 11월 2일', '합성님이 들어왔습니다.', '여기서부터 안 읽은 메시지', '[동영상]', '[파일] 합성.pdf', '[이모티콘]', '[카카오톡에서 확인]']) assert.ok(text.includes(part), part);
});

test('what is being sent shows on its own line', () => {
  fakeDom();
  const container = document.createElement('div');
  renderTerminal(container, room([], { outbox: [{ id: 'out-1', status: 'unconfirmed', text: '보낸 글', photoCount: 1 }] }), handlers(), new Set());
  assert.match(words(container), /나: 사진 1장 · 보낸 글 \(전송을 확인하지 못했어요\)/);
});

test('messages on their way each get a line, in the order sent', () => {
  fakeDom();
  const container = document.createElement('div');
  renderTerminal(container, room([], { outbox: [{ id: 'out-1', status: 'sent', text: '하나', photoCount: 0, time: '오후 7:01' }, { id: 'out-2', status: 'sending', text: '둘', photoCount: 0, time: '오후 7:02' }] }), handlers(), new Set());
  const text = words(container);
  // A message on its way looks sent (2026-11-18 user request); only a failure is marked.
  assert.match(text, /\[19:01\] 나: 하나\[19:02\] 나: 둘$/);
});

test('the wait for a room is a single line', () => {
  fakeDom();
  const container = document.createElement('div');
  renderTerminal(container, room([], { loading: true }), handlers(), new Set());
  assert.equal(words(container), '대화를 불러오고 있어요');
});

test('a photo someone has not read keeps its count, and an opened video says where it plays', () => {
  fakeDom();
  const container = document.createElement('div');
  const opened = new Set(['video-1']);
  renderTerminal(container, room([message({ kind: 'photo', text: null, imageId: 'image-1', unreadCount: 2 }), message({ kind: 'video', text: null, imageId: 'video-1' })]), handlers(), opened);
  assert.match(words(container), /\[사진\] \(2\)/);
  assert.match(words(container), /재생은 카카오톡에서/);
});

test('the page sets a saved theme before anything is drawn', () => {
  const html = readFileSync(new URL('../sidepanel.html', import.meta.url), 'utf8');
  assert.ok(html.indexOf('src/theme-boot.js') > 0 && html.indexOf('src/theme-boot.js') < html.indexOf('</head>'));
  const script = readFileSync(new URL('../src/theme-boot.js', import.meta.url), 'utf8');
  const root = { dataset: {} };
  new Function('localStorage', 'document', script)({ getItem: key => (key === 'sidechat.theme' ? 'terminal' : null) }, { documentElement: root });
  assert.equal(root.dataset.theme, 'terminal');
  const other = { dataset: {} };
  new Function('localStorage', 'document', script)({ getItem: () => { throw new Error('blocked'); } }, { documentElement: other });
  assert.equal(other.dataset.theme, undefined);
});

test('a date with no label yet is a plain rule that asks for its label once in view', () => {
  fakeDom();
  const container = document.createElement('div');
  const seen = [];
  const asked = [];
  const calls = { ...handlers(), onDate: id => asked.push(id), whenSeen: (node, keys, load) => seen.push({ node, keys, load }) };
  renderTerminal(container, room([message({ kind: 'date', text: null, itemId: 'date-1' })]), calls, new Set());
  assert.equal(container.children.length, 1);
  assert.equal(container.children[0].className, 'term-rule');
  assert.deepEqual(seen.map(entry => entry.keys), [['date:date-1']]);
  assert.deepEqual(asked, [], 'nothing is read before the rule shows');
  seen[0].load();
  assert.deepEqual(asked, ['date-1']);
});

test("KakaoTalk's read marker is a divider, not a message, and the panel adds no second one", async () => {
  fakeDom();
  const { renderThread } = await import('../src/view-room.mjs');
  const marker = message({ kind: 'system', sender: null, time: null, text: '여기까지 읽었습니다', unreadCount: null });
  const thread = room([message({ time: null }), marker, message({ text: '뒤' })], { firstUnreadIndex: 2 });
  for (const render of [renderThread, renderTerminal]) {
    const container = document.createElement('div');
    render(container, thread, handlers(), new Set());
    const rules = container.children.filter(node => ['unread-line', 'term-rule'].includes(node.className));
    assert.deepEqual(rules.map(node => node.textContent), ['여기까지 읽었습니다'], render.name);
    assert.ok(!find(container, node => node.className === 'system' || node.className === 'term-dim'), render.name);
  }
});

test('a reply shows whom it answers and the quoted text above its own, in both themes', async () => {
  fakeDom();
  const { renderThread } = await import('../src/view-room.mjs');
  const asked = [];
  const calls = { ...handlers(), onReply: id => asked.push(id), whenSeen: (node, keys, load) => load() };
  const reply = message({ text: '합성 답장 본문', replyId: 'r1' });
  for (const [render, quoteClass] of [[renderThread, 'reply'], [renderTerminal, 'term-reply']]) {
    const ready = document.createElement('div');
    render(ready, room([reply], { replies: { r1: { status: 'ready', to: '합성', quote: '인용한 글' } } }), calls, new Set());
    const quote = find(ready, node => node.className === quoteClass);
    assert.ok(quote, render.name);
    assert.match(words(quote), /합성에게 답장/);
    assert.match(words(quote), /인용한 글/);
    assert.ok(words(ready).indexOf('인용한 글') < words(ready).indexOf('합성 답장 본문'), render.name);
    const waiting = document.createElement('div');
    render(waiting, room([reply]), calls, new Set());
    assert.match(words(find(waiting, node => node.className === quoteClass)), /답장/, render.name);
  }
  assert.deepEqual([...new Set(asked)], ['r1']);
});

test("a channel card's buttons open the card in KakaoTalk, in both themes", async () => {
  fakeDom();
  const { renderThread } = await import('../src/view-room.mjs');
  for (const render of [renderThread, renderTerminal]) {
    const calls = handlers();
    const container = document.createElement('div');
    render(container, room([message({ text: '주문이 접수됐어요.', buttons: true, itemId: 'item-4' }), message({ text: '보통 글' })]), calls, new Set());
    const opens = [];
    const walk = node => { if (/카카오톡에서 열기/.test(node.textContent ?? '') && node.click) opens.push(node); (node.children ?? []).forEach(walk); };
    walk(container);
    assert.equal(opens.length, 1, render.name);
    opens[0].click();
    assert.deepEqual(calls.calls, [['show', 'item-4']], render.name);
  }
});

test('a message on its way looks like one sent, with its time; a failure is still marked', async () => {
  fakeDom();
  const { renderThread } = await import('../src/view-room.mjs');
  const container = document.createElement('div');
  renderThread(container, room([], { outbox: [{ id: 'out-1', status: 'sending', text: '바로 보임', photoCount: 0, time: '오후 7:01' },
    { id: 'out-2', status: 'failed', text: '실패', photoCount: 0, time: '오후 7:02' }] }), handlers(), new Set());
  const [sending, failed] = container.children;
  assert.ok(!find(sending, node => /pending/.test(node.className)), 'no waiting look');
  assert.ok(!/보내는 중/.test(words(sending)));
  assert.match(words(sending), /오후 7:01/);
  assert.match(words(failed), /보내지 못했어요/);
});

test('a reply that could not be read opens its place in KakaoTalk', async () => {
  fakeDom();
  const { renderThread } = await import('../src/view-room.mjs');
  const calls = handlers();
  const container = document.createElement('div');
  renderThread(container, room([message({ text: '합성 답장 본문', replyId: 'r1' })], { replies: { r1: { status: 'fallback', tries: 2 } } }), calls, new Set());
  const open = find(container, node => node.tag === 'button' && /카카오톡에서 보기/.test(node.textContent));
  assert.ok(open);
  open.click();
  assert.deepEqual(calls.calls, [['show', 'r1']]);
});
