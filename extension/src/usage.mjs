// Beta usage (spec 7.10): the panel only reports its theme. Consent is chosen in the Sidechat app; the host keeps the numbers.
export async function reportUsage(bridge, capabilities, params) {
  if (!capabilities.includes('setUsage')) return null;
  try { return await bridge.request('setUsage', params); } catch { return null; }
}
