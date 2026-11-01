// Runs before the first paint, so a panel in the terminal theme never shows the bright look first.
try { if (localStorage.getItem('sidechat.theme') === 'terminal') document.documentElement.dataset.theme = 'terminal'; } catch { /* The default look is fine. */ }
