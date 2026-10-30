// Composer helpers shared by the room model and the room view.
export const PHOTO_TYPES = { 'image/jpeg': 'jpeg', 'image/png': 'png', 'image/heic': 'heic', 'image/heif': 'heic', 'image/gif': 'gif', 'image/webp': 'webp' };
export const MAX_ATTACHMENTS = 10;
export const MAX_PHOTO_BYTES = 20 * 1024 * 1024;

export function checkAttachment(file) {
  if (!Object.hasOwn(PHOTO_TYPES, file?.type)) return { ok: false, reason: 'type' };
  if (!(file.size <= MAX_PHOTO_BYTES)) return { ok: false, reason: 'size' };
  return { ok: true };
}
