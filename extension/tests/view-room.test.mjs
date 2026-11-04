import test from 'node:test';
import assert from 'node:assert/strict';
import { kakaoWidth } from '../src/view-room.mjs';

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
