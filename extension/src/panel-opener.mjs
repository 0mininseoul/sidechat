export async function prepareSidePanelOpener(chromeApi) {
  if (typeof chromeApi?.sidePanel?.open !== 'function' || typeof chromeApi?.windows?.getCurrent !== 'function') return null;
  let windowId;
  try {
    const currentWindow = await chromeApi.windows.getCurrent();
    if (!Number.isSafeInteger(currentWindow?.id) || currentWindow.id < 0) return null;
    windowId = currentWindow.id;
  } catch { return null; }
  return () => {
    try {
      // Keep this public API call synchronous within the later click gesture.
      return Promise.resolve(chromeApi.sidePanel.open({ windowId })).then(() => true, () => false);
    } catch { return Promise.resolve(false); }
  };
}
