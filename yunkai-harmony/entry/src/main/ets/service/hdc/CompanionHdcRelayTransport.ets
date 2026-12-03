import { http } from '@kit.NetworkKit';
import {
  HdcActionRequest,
  HdcActionResponse,
  HdcTransport,
  parseHdcActionResponse,
  sanitizeRelayError
} from './HdcTransport';

export class CompanionHdcRelayTransport implements HdcTransport {
  readonly kind: 'COMPANION_RELAY' = 'COMPANION_RELAY';
  readonly endpointKey: string;
  private readonly relayUrl: string;
  private readonly relayToken: string;
  private readonly timeoutMs: number;

  constructor(relayUrl: string, relayToken: string, timeoutMs: number = 15000) {
    this.relayUrl = relayUrl.trim().replace(/\/+$/, '');
    this.endpointKey = CompanionHdcRelayTransport.normalizeEndpoint(this.relayUrl).toLowerCase();
    this.relayToken = relayToken.trim();
    this.timeoutMs = timeoutMs > 0 ? timeoutMs : 15000;
  }

  static normalizeEndpoint(baseUrl: string): string {
    const trimmed = baseUrl.trim().replace(/\/+$/, '');
    if (trimmed === '') {
      return '';
    }
    if (trimmed.endsWith('/v1/action')) {
      return trimmed;
    }
    return `${trimmed}/v1/action`;
  }

  static isTransportAllowed(baseUrl: string, token: string): boolean {
    const trimmed = baseUrl.trim().toLowerCase();
    if (trimmed.startsWith('https://')) {
      return true;
    }
    if (!trimmed.startsWith('http://')) {
      return false;
    }
    const rest = trimmed.slice('http://'.length);
    const slashIdx = rest.indexOf('/');
    const authority = slashIdx >= 0 ? rest.slice(0, slashIdx) : rest;
    const host = authority.startsWith('[')
      ? authority.slice(0, Math.max(0, authority.indexOf(']') + 1))
      : authority.split(':')[0];
    if (host === '127.0.0.1' || host === 'localhost' || host === '[::1]') {
      return true;
    }
    // Allow private LAN RFC1918 Companion endpoints only when bearer token auth is configured.
    if (token.trim() === '') {
      return false;
    }
    if (host.startsWith('10.') || host.startsWith('192.168.')) {
      return true;
    }
    const m172 = /^172\.(\d+)\./.exec(host);
    if (m172 !== null) {
      const second = parseInt(m172[1], 10);
      return second >= 16 && second <= 31;
    }
    return false;
  }

  isConfigured(): boolean {
    return CompanionHdcRelayTransport.isTransportAllowed(this.relayUrl, this.relayToken);
  }

  async probe(): Promise<boolean> {
    if (!this.isConfigured()) {
      return false;
    }
    const resp = await this.execAction({ action: 'probe', displayId: 0 });
    return resp.ok;
  }

  async execAction(req: HdcActionRequest): Promise<HdcActionResponse> {
    if (!this.relayUrl.startsWith('http://') && !this.relayUrl.startsWith('https://')) {
      return { ok: false, displayId: req.displayId, detail: 'relay_url_not_configured' };
    }
    if (!this.isConfigured()) {
      return { ok: false, displayId: req.displayId, detail: 'relay_insecure_nonlocal_http_blocked' };
    }
    const url = CompanionHdcRelayTransport.normalizeEndpoint(this.relayUrl);
    let hr: http.HttpRequest | null = null;
    try {
      hr = http.createHttp();
      const headers: Record<string, string> = {
        'Content-Type': 'application/json'
      };
      if (this.relayToken !== '') {
        headers['Authorization'] = `Bearer ${this.relayToken}`;
      }
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(req),
        connectTimeout: Math.min(5000, this.timeoutMs),
        readTimeout: this.timeoutMs,
        expectDataType: http.HttpDataType.STRING
      };
      const resp = await hr.request(url, opt);
      const raw = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        const parsedErr = parseHdcActionResponse(raw, req.displayId);
        return {
          ok: false,
          displayId: req.displayId,
          detail: sanitizeRelayError(`http_${resp.responseCode}:${parsedErr.detail}`, this.relayToken),
          uncertain: resp.responseCode >= 500
        };
      }
      const parsed = parseHdcActionResponse(raw, req.displayId);
      parsed.detail = sanitizeRelayError(parsed.detail, this.relayToken);
      return parsed;
    } catch (e) {
      return {
        ok: false,
        displayId: req.displayId,
        detail: sanitizeRelayError((e as Error).message, this.relayToken),
        uncertain: true
      };
    } finally {
      if (hr !== null) {
        try {
          hr.destroy();
        } catch (_e) {
          // Ignore cleanup failure.
        }
      }
    }
  }
}
