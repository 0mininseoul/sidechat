import test from 'node:test';
import assert from 'node:assert/strict';
import { shouldSend, splitLinks } from '../src/compose.mjs';

test('Enter sends, but not while composing Hangul or with Shift', () => {
  assert.equal(shouldSend({ key: 'Enter', shiftKey: false, isComposing: false, keyCode: 13 }), true);
  assert.equal(shouldSend({ key: 'Enter', shiftKey: true, isComposing: false, keyCode: 13 }), false);
  assert.equal(shouldSend({ key: 'Enter', shiftKey: false, isComposing: true, keyCode: 13 }), false);
  assert.equal(shouldSend({ key: 'Enter', shiftKey: false, isComposing: false, keyCode: 229 }), false);
  assert.equal(shouldSend({ key: 'a', shiftKey: false, isComposing: false, keyCode: 65 }), false);
});

test('links are split out of text without trailing punctuation', () => {
  assert.deepEqual(splitLinks('보세요 https://a.example/x) 끝'), [{ text: '보세요 ' }, { url: 'https://a.example/x' }, { text: ') 끝' }]);
  assert.deepEqual(splitLinks('http://b.example/a?b=1, 그리고'), [{ url: 'http://b.example/a?b=1' }, { text: ', 그리고' }]);
  assert.deepEqual(splitLinks('링크 없음'), [{ text: '링크 없음' }]);
  assert.deepEqual(splitLinks('javascript:alert(1)'), [{ text: 'javascript:alert(1)' }]);
});
