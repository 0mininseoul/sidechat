import test from 'node:test';
import assert from 'node:assert/strict';
import { askForPicture, backdropPlacement, panelOrigin, pictureFrom, readSavedPicture, savePicture } from '../src/backdrop.mjs';

test('the picture covers the screen with room for the blur, and the panel shows the part behind it', () => {
  const spot = backdropPlacement({ width: 480, height: 270 }, { width: 1800, height: 1169 }, { x: 1400, y: 60 });
  const scale = (1169 + 120) / 270;
  assert.equal(Math.round(spot.height), 1289);
  assert.equal(Math.round(spot.width), Math.round(480 * scale));
  assert.equal(Math.round(spot.x), Math.round((1800 - 480 * scale) / 2 - 1400));
  assert.equal(Math.round(spot.y), -60 - 60);
});

test('a picture narrower than the screen is scaled to its width and centred', () => {
  const spot = backdropPlacement({ width: 300, height: 400 }, { width: 1200, height: 800 }, { x: 0, y: 0 });
  assert.equal(Math.round(spot.width), 1320);
  assert.equal(Math.round(spot.height), 1760);
  assert.equal(Math.round(spot.x), -60);
  assert.equal(Math.round(spot.y), -480);
});

test('the panel sits at the bottom right of its window', () => {
  const origin = panelOrigin({ screenX: 0, screenY: 39, outerWidth: 1800, outerHeight: 1084, innerWidth: 360, innerHeight: 960, screen: { availLeft: 0, availTop: 39 } });
  assert.deepEqual(origin, { x: 1430, y: 114 });
});

test('a window on a second display is measured from that display', () => {
  const origin = panelOrigin({ screenX: 1900, screenY: 100, outerWidth: 1000, outerHeight: 800, innerWidth: 300, innerHeight: 700, screen: { availLeft: 1800, availTop: 25 } });
  assert.deepEqual(origin, { x: 790, y: 165 });
});

test('a host image becomes a data URL with its size', () => {
  assert.deepEqual(pictureFrom({ mime: 'image/jpeg', base64: 'QUJD', width: 480, height: 270 }), { url: 'data:image/jpeg;base64,QUJD', width: 480, height: 270 });
});

test('the picture is asked for in one message, so the panel needs no connection to KakaoTalk', async () => {
  const sent = [];
  const picture = await askForPicture(async (name, request) => {
    sent.push([name, request]);
    return { version: 1, id: request.id, ok: true, data: { mime: 'image/jpeg', base64: 'QUJD', width: 480, height: 270 } };
  });
  assert.deepEqual(sent, [['com.sidechat.host', { version: 1, id: 'wallpaper', command: 'getWallpaper' }]]);
  assert.deepEqual(picture, { url: 'data:image/jpeg;base64,QUJD', width: 480, height: 270 });
});

test('a host without the picture leaves the panel as it is', async () => {
  const refused = async (_, request) => ({ version: 1, id: request.id, ok: false, error: { code: 'WALLPAPER_UNAVAILABLE', message: 'x' } });
  assert.equal(await askForPicture(refused), null);
});

test('the picture survives a reload', () => {
  const stored = new Map();
  const storage = { getItem: key => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, value) };
  const picture = { url: 'data:image/jpeg;base64,QUJD', width: 480, height: 270 };
  savePicture(storage, picture);
  assert.deepEqual(readSavedPicture(storage), picture);
});

test('nothing saved, broken data or blocked storage only means no picture yet', () => {
  assert.equal(readSavedPicture({ getItem: () => null }), null);
  assert.equal(readSavedPicture({ getItem: () => '{broken' }), null);
  assert.equal(readSavedPicture({ getItem: () => '{"url":"javascript:alert(1)","width":1,"height":1}' }), null);
  assert.equal(readSavedPicture({ getItem: () => { throw new Error('blocked'); } }), null);
  assert.doesNotThrow(() => savePicture({ setItem: () => { throw new Error('full'); } }, { url: 'data:image/jpeg;base64,QUJD', width: 1, height: 1 }));
});
