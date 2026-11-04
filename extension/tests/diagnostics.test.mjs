import test from 'node:test';
import assert from 'node:assert/strict';
import { diagnosticText } from '../src/diagnostics.mjs';

const host = { hostVersion: '0.1.2', macOS: '26.5.1', kakaoVersion: '26.9.0', kakaoPane: 'friends', kakaoLists: 'single', listShape: 'heading', trusted: true, captureAllowed: false, publicWindows: 0, serverWindows: 6 };

test('the report lists versions, states and counts', () => {
  assert.equal(diagnosticText({ extensionVersion: '0.1.2', theme: 'terminal', tab: 'openChats', connection: 'connected', rowCount: 1976, error: 'KAKAO_FULL_SCREEN', host, installId: '0f8e2c1a-1b2c-4d3e-8f90-112233445566',
    photos: { ok: 37, failures: { CAPTURE_FAILED: 2, AX_TIMEOUT: 1 }, slowestMs: 5400 } }), [
    'Sidechat 진단',
    '확장: 0.1.2',
    '보조 프로그램: 0.1.2',
    'macOS: 26.5.1',
    '카카오톡: 26.9.0',
    '카카오톡 탭: 친구',
    '채팅 목록: 하나',
    '목록 구조: heading',
    '연결: connected',
    '테마: terminal',
    '목록: 오픈채팅',
    '채팅방 수: 1976',
    '손쉬운 사용: 켜짐',
    '화면 기록: 꺼짐',
    '보이는 창: 0',
    '전체 창: 6',
    '설치 ID: 0f8e2c1a-1b2c-4d3e-8f90-112233445566',
    '사진: 성공 37 · 실패 CAPTURE_FAILED 2, AX_TIMEOUT 1 · 가장 느림 5.4초',
    '오류: KAKAO_FULL_SCREEN',
  ].join('\n'));
});

test('with no connection the report says what it could not ask', () => {
  const text = diagnosticText({ extensionVersion: '0.1.2', theme: 'glass', connection: 'offline', rowCount: null, error: null, host: null });
  assert.match(text, /보조 프로그램: 확인 불가/);
  assert.match(text, /채팅방 수: 확인 불가/);
  assert.match(text, /오류: 없음/);
  assert.match(text, /설치 ID: 없음/);
  assert.match(text, /사진: 없음/);
  assert.match(text, /목록: 채팅/);
  assert.match(text, /카카오톡 탭: 확인 불가/);
  assert.match(text, /채팅 목록: 확인 불가/);
  assert.match(text, /목록 구조: 확인 불가/);
});

test('the chat list\'s shape and where its check stopped are named', () => {
  const lines = extra => diagnosticText({ extensionVersion: '0.1.6', theme: 'glass', connection: 'connected', rowCount: null, error: null, host: { ...host, ...extra } }).split('\n');
  assert.ok(lines({ kakaoLists: 'split', listShape: 'ok' }).includes('채팅 목록: 나눔(채팅·오픈채팅)'));
  assert.ok(lines({ kakaoLists: 'split', listShape: 'ok' }).includes('목록 구조: 정상'));
  assert.ok(lines({ kakaoLists: null, listShape: 'tables' }).includes('채팅 목록: 확인 불가'));
  assert.ok(lines({ kakaoLists: null, listShape: 'tables' }).includes('목록 구조: tables'));
});

test('KakaoTalk\'s pane is named in its own words, and an unknown screen says so', () => {
  const pane = kakaoPane => diagnosticText({ extensionVersion: '0.1.5', theme: 'glass', connection: 'connected', rowCount: null, error: null, host: { ...host, kakaoPane } })
    .split('\n').find(line => line.startsWith('카카오톡 탭:'));
  assert.equal(pane('chatrooms'), '카카오톡 탭: 채팅');
  assert.equal(pane('more'), '카카오톡 탭: 더보기');
  assert.equal(pane('unknown'), '카카오톡 탭: 알 수 없음');
  assert.equal(pane(null), '카카오톡 탭: 확인 불가');
  assert.equal(pane(undefined), '카카오톡 탭: 확인 불가');
});

test('only known fields reach the report, so nothing else a reply carries can be copied', () => {
  const text = diagnosticText({ extensionVersion: '0.1.2', theme: 'glass', connection: 'connected', rowCount: 1, error: null, host: { ...host, title: '합성 방 이름' } });
  assert.doesNotMatch(text, /합성 방 이름/);
});
