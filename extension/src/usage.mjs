// Beta usage (spec 7.10): the panel only reports its theme and turns consent on or off. The host keeps the numbers.
export async function reportUsage(bridge, capabilities, params) {
  if (!capabilities.includes('setUsage')) return null;
  try { return await bridge.request('setUsage', params); } catch { return null; }
}

export const usageLabel = consent => (consent === true ? '사용량 켬' : '사용량 끔');

export function usageTitle(consent) {
  return consent === true
    ? '하루 한 번 숫자만 보내요. 대화 내용은 보내지 않아요. 누르면 꺼요.'
    : '켜면 하루 한 번 패널·방을 연 횟수와 보낸 메시지 수만 보내요. 대화 내용은 보내지 않아요.';
}
