import test from 'node:test';
import assert from 'node:assert/strict';
import { quoteMatches, quotedIndex } from '../src/reply-find.mjs';

const text = (body, extra = {}) => ({ kind: 'text', mine: false, sender: '합성 A', time: null, text: body, imageId: null, images: [], ...extra });
const reply = (body, extra = {}) => text(body, { replyId: 'r1', ...extra });

test('a cut quote matches the start of its message, whatever the spacing, punctuation and emoji', () => {
  assert.ok(quoteMatches('내일 회의는 3시에 시작해요 그전에 자료…', '내일 회의는 3시에 시작해요! 🙂 그전에 자료를 한 번 봐 주세요.'));
  assert.ok(quoteMatches('내일회의는3시에', '내일 회의는\n3시에 시작해요'));
  assert.ok(!quoteMatches('모레 회의', '내일 회의는 3시에 시작해요'));
});

test('a letter or two misread still matches, but a short quote must match exactly', () => {
  assert.ok(quoteMatches('내일 회의는 3시예 시작해요', '내일 회의는 3시에 시작해요'));
  assert.ok(!quoteMatches('네', '내'));
  assert.ok(!quoteMatches('', '내일'));
});

test('the nearest earlier message wins, and one from whom the reply names comes first', () => {
  const messages = [
    text('확인했어요', { sender: '합성 B' }),
    text('확인했어요'),
    text('확인했어요', { sender: '합성 B' }),
    reply('좋아요'),
  ];
  assert.equal(quotedIndex(messages, 3, { to: '합성 A', quote: '확인했어요' }), 1);
  assert.equal(quotedIndex(messages, 3, { to: '합성 C', quote: '확인했어요' }), 2);
  assert.equal(quotedIndex(messages, 3, { to: null, quote: '확인했어요' }), 2);
});

test('"나" is the reader, and a later message is never the original', () => {
  const messages = [text('점심 먹자', { mine: true, sender: null }), text('점심 먹자'), reply('그래', { mine: true }), text('점심 먹자', { mine: true })];
  assert.equal(quotedIndex(messages, 2, { to: '나', quote: '점심 먹자' }), 0);
});

test('a photo quote goes to the nearest earlier photo; dates, notices and an unread quote go nowhere', () => {
  const messages = [{ kind: 'photo', mine: false, sender: '합성 A', imageId: 'i1', images: [] }, { kind: 'date', text: '사진' }, { kind: 'system', text: '사진' }, reply('예쁘다')];
  assert.equal(quotedIndex(messages, 3, { to: '합성 A', quote: '사진' }), 0);
  assert.equal(quotedIndex(messages, 3, { to: '합성 A', quote: '없는 글' }), -1);
  assert.equal(quotedIndex(messages, 3, { to: '합성 A', quote: null }), -1);
  assert.equal(quotedIndex(messages, -1, { to: '합성 A', quote: '사진' }), -1);
});
