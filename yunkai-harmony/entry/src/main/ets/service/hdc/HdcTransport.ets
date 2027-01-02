export type HdcActionKind =
  'probe' | 'dumpLayout' | 'screenCap' | 'clickAt' | 'swipeBetween' |
  'longPress' | 'inputText' | 'listApps' | 'openApp' |
  'pressBack' | 'pressHome' | 'triggerKey' | 'probeCapabilities' | 'virtualDisplay' | 'releaseVirtualDisplay';

export interface HdcActionRequest {
  action: HdcActionKind;
  displayId: number;
  x?: number;
  y?: number;
  x2?: number;
  y2?: number;
  speed?: number;
  keyCode?: number;
  bundleName?: string;
  text?: string;
  extra?: Record<string, string>;
}

export interface HdcActionResponse {
  ok: boolean;
  displayId: number;
  bundleName?: string;
  layoutJson?: string;
  imageBase64?: string;
  capabilitiesJson?: string;
  appsJson?: string;
  detail: string;
  uncertain?: boolean;
}

export interface HdcTransport {
  readonly kind: 'COMPANION_RELAY' | 'NATIVE_DIRECT';
  readonly endpointKey?: string;
  probe(): Promise<boolean>;
  execAction(req: HdcActionRequest): Promise<HdcActionResponse>;
}

interface ParsedRelayResponse {
  ok?: boolean;
  displayId?: number;
  bundleName?: string;
  layoutJson?: string;
  imageBase64?: string;
  capabilitiesJson?: string;
  detail?: string;
  error?: string;
}

export function sanitizeRelayError(raw: string, token: string): string {
  let cleaned = raw;
  if (token !== '' && cleaned.includes(token)) {
    cleaned = cleaned.split(token).join('[redacted-token]');
  }
  cleaned = cleaned
    .replace(/Bearer\s+[^\s,;}"']+/gi, 'Bearer [redacted-token]')
    .replace(/\b(?:token|relayToken)\s*[:=]\s*[^\s,;}"']+/gi, 'token=[redacted]');
  return cleaned;
}

export function parseHdcActionResponse(rawJson: string, fallbackDisplayId: number): HdcActionResponse {
  if (rawJson.trim() === '') {
    return { ok: false, displayId: fallbackDisplayId, detail: 'empty_relay_response', uncertain: true };
  }
  try {
    const obj = JSON.parse(rawJson) as ParsedRelayResponse;
    const detailText = typeof obj.detail === 'string' && obj.detail !== ''
      ? obj.detail
      : (typeof obj.error === 'string' ? obj.error : '');
    const validDisplayId = typeof obj.displayId === 'number' && Number.isInteger(obj.displayId) && obj.displayId >= 0;
    if (obj.ok === true && !validDisplayId) {
      return {
        ok: false,
        displayId: fallbackDisplayId,
        detail: 'missing_or_invalid_relay_display_id'
      };
    }
    return {
      ok: obj.ok === true,
      displayId: validDisplayId ? (obj.displayId as number) : fallbackDisplayId,
      bundleName: typeof obj.bundleName === 'string' ? obj.bundleName : undefined,
      layoutJson: typeof obj.layoutJson === 'string' ? obj.layoutJson : undefined,
      imageBase64: typeof obj.imageBase64 === 'string' ? obj.imageBase64 : undefined,
      capabilitiesJson: typeof obj.capabilitiesJson === 'string' ? obj.capabilitiesJson : undefined,
      detail: detailText !== '' ? detailText : (obj.ok === true ? 'ok' : 'relay_failed')
    };
  } catch (_e) {
    return { ok: false, displayId: fallbackDisplayId, detail: 'invalid_relay_json', uncertain: true };
  }
}
