/** @OnlyCurrentDoc */
// Sidechat beta usage receiver. Paste into the spreadsheet's Extensions > Apps Script and deploy as a web app
// (execute as me, anyone can access). The host posts one row per install per day. Numbers only: no room names,
// people, previews, message text or times. Kept only for the beta's demand check (spec 7.10). Dates and
// received_at are Korean time (KST).
const SHEET_NAME = 'usage';
const HEADERS = ['received_at', 'install_id', 'date', 'app_version', 'panel_opens', 'room_opens', 'messages_sent', 'theme'];
const THEMES = ['glass', 'terminal'];

function doPost(e) {
  let body;
  try {
    body = JSON.parse(e.postData.contents);
  } catch (err) {
    return reply({ ok: false, error: 'BAD_JSON' });
  }
  const row = usageRow(body);
  if (!row) return reply({ ok: false, error: 'BAD_FIELDS' });
  const lock = LockService.getScriptLock();
  lock.waitLock(10000);
  try {
    usageSheet().appendRow([receivedAt()].concat(row));
  } finally {
    lock.releaseLock();
  }
  return reply({ ok: true });
}

// Returns the row to store, or null when any field is missing or out of shape. Unknown fields are dropped.
function usageRow(b) {
  if (!b || typeof b !== 'object') return null;
  const id = String(b.installId || '');
  const date = String(b.date || '');
  const version = String(b.appVersion || '');
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(id)) return null;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !/^\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(version)) return null;
  const counts = ['panelOpens', 'roomOpens', 'messagesSent'].map(k => b[k]);
  if (!counts.every(n => Number.isInteger(n) && n >= 0 && n <= 100000)) return null;
  if (THEMES.indexOf(b.theme) < 0) return null;
  return [id, date, version].concat(counts, [b.theme]);
}

// Written as KST text, so the sheet reads the same whatever its own time zone setting is.
function receivedAt() {
  return Utilities.formatDate(new Date(), 'Asia/Seoul', 'yyyy-MM-dd HH:mm:ss');
}

function usageSheet() {
  const book = SpreadsheetApp.getActiveSpreadsheet();
  let sheet = book.getSheetByName(SHEET_NAME);
  if (!sheet) sheet = book.insertSheet(SHEET_NAME);
  if (sheet.getLastRow() === 0) sheet.appendRow(HEADERS);
  return sheet;
}

function reply(value) {
  return ContentService.createTextOutput(JSON.stringify(value)).setMimeType(ContentService.MimeType.JSON);
}
