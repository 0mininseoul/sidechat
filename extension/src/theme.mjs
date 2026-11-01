// The panel's two looks. The choice is a setting and says nothing about any conversation, so it lives in localStorage.
const THEME_KEY = 'sidechat.theme';
const LABELS = { glass: '유리', terminal: '터미널' };

export const themeLabel = theme => LABELS[theme];
export const otherTheme = theme => (theme === 'terminal' ? 'glass' : 'terminal');

export function readTheme(storage) {
  try { return storage.getItem(THEME_KEY) === 'terminal' ? 'terminal' : 'glass'; } catch { return 'glass'; }
}

export function saveTheme(storage, theme) {
  try { storage.setItem(THEME_KEY, theme); } catch { /* The panel only opens in the default look next time. */ }
}
