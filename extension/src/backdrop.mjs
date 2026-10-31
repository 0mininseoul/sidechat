// Glass behind the panel. The browser paints an opaque page behind an extension's panel, so the panel cannot be
// see-through. It shows the part of the desktop picture that lies behind it instead, blurred and veiled by the
// stylesheet. The picture comes from the host in a single message that never touches KakaoTalk, so it does not wait for
// a connection, and the last one is kept here so the next panel starts with it.
import { HOST_NAME, validateResponse } from './protocol.mjs';

const KEY = 'sidechat.backdrop';
const PANEL_INSET = 10; // The browser's gap around the panel; the blur hides any difference.
const BLUR_MARGIN = 60; // How far the blurred layer reaches past the panel (.backdrop-image), so it must find picture there.

export function backdropPlacement(picture, screenSize, origin) {
  const scale = Math.max((screenSize.width + 2 * BLUR_MARGIN) / picture.width, (screenSize.height + 2 * BLUR_MARGIN) / picture.height);
  const width = picture.width * scale;
  const height = picture.height * scale;
  return { width, height, x: (screenSize.width - width) / 2 - origin.x, y: (screenSize.height - height) / 2 - origin.y };
}

// Measured from the display's usable area, which starts below the menu bar; the blur hides that difference too.
export function panelOrigin(view) {
  return {
    x: view.screenX - view.screen.availLeft + view.outerWidth - view.innerWidth - PANEL_INSET,
    y: view.screenY - view.screen.availTop + view.outerHeight - view.innerHeight - PANEL_INSET,
  };
}

export const pictureFrom = image => ({ url: `data:${image.mime};base64,${image.base64}`, width: image.width, height: image.height });

export async function askForPicture(send) {
  const request = { version: 1, id: 'wallpaper', command: 'getWallpaper' };
  const reply = validateResponse(await send(HOST_NAME, request), request);
  return reply.ok ? pictureFrom(reply.data) : null;
}

export function readSavedPicture(storage) {
  try {
    const picture = JSON.parse(storage.getItem(KEY));
    return picture?.url?.startsWith('data:image/jpeg;base64,') && picture.width > 0 && picture.height > 0 ? picture : null;
  } catch { return null; }
}

export function savePicture(storage, picture) {
  try { storage.setItem(KEY, JSON.stringify(picture)); } catch { /* The picture only comes back later. */ }
}
