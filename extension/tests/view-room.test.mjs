import test from 'node:test';
import assert from 'node:assert/strict';
import { cardLines, cardPhotoIndices, kakaoWidth } from '../src/view-room.mjs';

// A photo is drawn at KakaoTalk's own width, so a time beside it neither shrinks it nor moves it off the right edge.
test('a photo takes KakaoTalk\'s width, up to 240px', () => {
  assert.equal(kakaoWidth({ width: 183, height: 122 }), '183px');
  assert.equal(kakaoWidth({ width: 87, height: 87 }), '87px');
  assert.equal(kakaoWidth({ width: 400, height: 300 }), '240px');
});

test('a photo without a known width is left to the layout', () => {
  assert.equal(kakaoWidth({ width: null, height: null }), '');
  assert.equal(kakaoWidth({ width: 0, height: 0 }), '');
});

test('a channel card takes the photo just before it, from the same channel at the same time', () => {
  const photo = (extra = {}) => ({ kind: 'photo', mine: false, sender: '합성 채널', time: '오전 9:00', ...extra });
  const card = (extra = {}) => ({ kind: 'text', mine: false, sender: '합성 채널', time: '오전 9:00', text: '카드', buttons: true, ...extra });
  assert.deepEqual([...cardPhotoIndices([photo(), card()])], [0]);
  assert.deepEqual([...cardPhotoIndices([photo({ time: '오전 8:59' }), card()])], []);
  assert.deepEqual([...cardPhotoIndices([photo({ sender: '다른 이' }), card()])], []);
  assert.deepEqual([...cardPhotoIndices([photo(), card({ buttons: false })])], []);
  assert.deepEqual([...cardPhotoIndices([card()])], []);
});

test('a card\'s head line, label-value lines and plain lines', () => {
  assert.deepEqual(cardLines('알림톡 도착\n상품\n예약 매장  합성 매장\n\n끝 문장'), {
    head: '알림톡 도착', rows: [{ text: '상품' }, { label: '예약 매장', value: '합성 매장' }, { text: '끝 문장' }] });
  assert.equal(cardLines('제목만').head, null);
  assert.deepEqual(cardLines('아주 긴 문장 안에서 두  칸이 띄어진 경우').rows, [{ text: '아주 긴 문장 안에서 두  칸이 띄어진 경우' }]);
});
