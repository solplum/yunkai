import { common } from '@kit.AbilityKit';
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { HdcActionRequest, HdcActionResponse, HdcTransport } from './HdcTransport';
import { HdcDirectClient } from './HdcDirectClient';

export interface ParsedDirectEndpoint {
  host: string;
  port: number;
}

interface DisplayCapsPayload {
  probeOk: boolean;
  wmMultiScreenEnable: boolean;
  canCreateVirtualScreen: boolean;
  rawParam: string;
  displayIds: number[];
}

const REMOTE_TMP_PREFIX: string = '/data/local/tmp/yunkai_direct_';

function isValidPort(port: number): boolean {
  return Number.isInteger(port) && port >= 1 && port <= 65535;
}

function isAllowedDirectHost(rawHost: string): boolean {
  const host = rawHost.trim().toLowerCase();
  // Restrict direct unencrypted HDC traffic strictly to on-device loopback.
  return host === '127.0.0.1' || host === 'localhost';
}

function isFiniteNonNeg(v: number | undefined): boolean {
  return typeof v === 'number' && Number.isFinite(v) && v >= 0;
}

function parseDisplayIds(dispOut: string): number[] {
  const ids: number[] = [];
  const re = /(?:^\s*DisplayId\s*[:=]\s*(\d+)\s*$|^-+\s*Display ID:\s*(\d+)\s*-+$)/gim;
  let m: RegExpExecArray | null = re.exec(dispOut);
  while (m !== null) {
    const rawId = m[1] !== undefined && m[1] !== '' ? m[1] : m[2];
    if (rawId !== undefined && rawId !== '') {
      const val = parseInt(rawId, 10);
      if (Number.isInteger(val) && val >= 0 && !ids.includes(val)) {
        ids.push(val);
      }
    }
    m = re.exec(dispOut);
  }
  return ids;
}

function parseForegroundBundle(dumpOut: string): string {
  const m = /bundle name \[([^\]]+)\][\s\S]{0,200}?state #FOREGROUND/.exec(dumpOut);
  return m !== null ? m[1].trim() : '';
}

function hasValidImageHeader(bytes: Uint8Array): boolean {
  if (bytes.length <= 1024) {
    return false;
  }
  const isPng = bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
  const isJpeg = bytes[0] === 0xff && bytes[1] === 0xd8;
  return isPng || isJpeg;
}

function makeTempPath(ext: string): string {
  const nonce = Math.floor(Math.random() * 100000000).toString(16);
  return `${REMOTE_TMP_PREFIX}${Date.now().toString(16)}_${nonce}.${ext}`;
}

export class NativeHdcDirectTransport implements HdcTransport {
  readonly kind: 'NATIVE_DIRECT' = 'NATIVE_DIRECT';
  readonly endpointKey: string;
  private readonly host: string;
  private readonly port: number;
  private readonly timeoutMs: number;
  private readonly ctx: common.Context | null;
  private readonly client: HdcDirectClient | null;
  private readonly b64: util.Base64Helper = new util.Base64Helper();

  constructor(
    host: string = '127.0.0.1',
    port: number = 8710,
    timeoutMs: number = 15000,
    ctx: common.Context | null = null,
    authWaitMs: number = 15000,
    useSharedClient: boolean = true
  ) {
    const rawHost = host.trim();
    this.host = rawHost.toLowerCase() === 'localhost' ? '127.0.0.1' : rawHost;
    this.port = port;
    this.timeoutMs = timeoutMs > 0 ? timeoutMs : 15000;
    this.ctx = ctx;
    this.endpointKey = `hdc-direct://${this.host}:${this.port}`;
    if (ctx !== null && NativeHdcDirectTransport.isEndpointAllowed(this.host, this.port)) {
      this.client = useSharedClient
        ? HdcDirectClient.getShared(this.host, this.port, ctx, this.timeoutMs, authWaitMs)
        : new HdcDirectClient(this.host, this.port, ctx, this.timeoutMs, authWaitMs);
    } else {
      this.client = null;
    }
  }

  static isEndpointAllowed(host: string, port: number): boolean {
    return isValidPort(port) && isAllowedDirectHost(host);
  }

  static parseEndpoint(raw: string): ParsedDirectEndpoint | null {
    const trimmed = raw.trim();
    if (trimmed === '') {
      return null;
    }
    if (/^\d{1,5}$/.test(trimmed)) {
      const barePort = parseInt(trimmed, 10);
      return isValidPort(barePort) ? { host: '127.0.0.1', port: barePort } : null;
    }
    const parts = trimmed.split(':');
    if (parts.length !== 2) {
      return null;
    }
    const host = parts[0].trim();
    const portStr = parts[1].trim();
    if (!/^\d{1,5}$/.test(portStr)) {
      return null;
    }
    const port = parseInt(portStr, 10);
    if (!NativeHdcDirectTransport.isEndpointAllowed(host, port)) {
      return null;
    }
    const normalizedHost = host.toLowerCase() === 'localhost' ? '127.0.0.1' : host;
    return { host: normalizedHost, port: port };
  }

  async close(): Promise<void> {
    if (this.client !== null) {
      await this.client.close();
    }
  }

  async probeTcpReachable(): Promise<boolean> {
    if (!NativeHdcDirectTransport.isEndpointAllowed(this.host, this.port)) {
      return false;
    }
    const tcp: socket.TCPSocket = socket.constructTCPSocketInstance();
    try {
      await tcp.connect({
        address: { address: this.host, port: this.port, family: 1 },
        timeout: Math.min(2500, this.timeoutMs)
      });
      return true;
    } catch (_e) {
      return false;
    } finally {
      try {
        await tcp.close();
      } catch (_e) {
        // Ignore close failure on unopened socket.
      }
    }
  }

  async probe(): Promise<boolean> {
    if (this.client === null) {
      return false;
    }
    const resp = await this.execAction({ action: 'probe', displayId: 0 });
    return resp.ok;
  }

  private async detectDisplays(): Promise<DisplayCapsPayload> {
    const client = this.client as HdcDirectClient;
    const paramRes = await client.execShell('param get const.window.multi_screen_enable', true, 8000);
    const rawParam = paramRes.stdout.trim();
    const multiLower = rawParam.toLowerCase();
    const wmMulti = paramRes.ok && (
      multiLower === '1' || multiLower === 'true' || multiLower === 'yes' || multiLower === 'on'
    );
    const dispRes = await client.execShell('hidumper -s DisplayManagerService -a -a', true, 8000);
    const displayIds = dispRes.ok ? parseDisplayIds(dispRes.stdout) : [];
    return {
      probeOk: dispRes.ok && displayIds.length > 0,
      wmMultiScreenEnable: wmMulti,
      canCreateVirtualScreen: wmMulti,
      rawParam: rawParam,
      displayIds: displayIds
    };
  }

  private async detectForegroundBundle(): Promise<string> {
    const client = this.client as HdcDirectClient;
    const res = await client.execShell('aa dump -a', true, 10000);
    if (!res.ok) {
      return '';
    }
    return parseForegroundBundle(res.stdout);
  }

  async execAction(req: HdcActionRequest): Promise<HdcActionResponse> {
    if (!Number.isInteger(req.displayId) || req.displayId < 0) {
      return { ok: false, displayId: 0, detail: 'invalid_display_id' };
    }
    if (!NativeHdcDirectTransport.isEndpointAllowed(this.host, this.port)) {
      return { ok: false, displayId: req.displayId, detail: 'native_direct_endpoint_not_allowed' };
    }
    if (this.ctx === null || this.client === null) {
      const reachable = await this.probeTcpReachable();
      return {
        ok: false,
        displayId: req.displayId,
        detail: reachable
          ? 'native_hdcd_context_required_for_rsa_handshake'
          : 'native_hdcd_unreachable_use_companion_relay'
      };
    }

    const client = this.client;
    const displayId = req.displayId;

    if (req.action === 'probe') {
      const res = await client.execShell('uitest --version', true, 10000);
      const ver = res.stdout.trim();
      return {
        ok: res.ok && ver !== '',
        displayId: 0,
        detail: res.ok && ver !== '' ? `uitest=${ver}` : (res.detail !== '' ? res.detail : 'probe_failed'),
        uncertain: res.uncertain
      };
    }

    if (req.action === 'probeCapabilities') {
      const caps = await this.detectDisplays();
      return {
        ok: caps.probeOk,
        displayId: displayId,
        capabilitiesJson: JSON.stringify(caps),
        detail: caps.probeOk ? 'ok' : 'display_probe_failed'
      };
    }

    if (displayId !== 0) {
      const caps = await this.detectDisplays();
      if (!caps.displayIds.includes(displayId)) {
        return {
          ok: false,
          displayId: displayId,
          detail: `display_${displayId}_unavailable_wm_multi=${caps.wmMultiScreenEnable}`
        };
      }
      if (
        req.action === 'dumpLayout' ||
        req.action === 'clickAt' ||
        req.action === 'swipeBetween' ||
        req.action === 'pressBack' ||
        req.action === 'triggerKey'
      ) {
        return {
          ok: false,
          displayId: displayId,
          detail: 'multi_display_input_requires_ohos_uitest_driver'
        };
      }
    }

    if (req.action === 'dumpLayout') {
      const remote = makeTempPath('json');
      try {
        const bundleBefore = await this.detectForegroundBundle();
        const dumpRes = await client.execShell(`uitest dumpLayout -p ${remote}`, true, 20000);
        if (!dumpRes.ok) {
          return {
            ok: false,
            displayId: displayId,
            detail: `dumpLayout_failed:${dumpRes.detail}`
          };
        }
        const bundleAfter = await this.detectForegroundBundle();
        if (bundleBefore === '' || bundleAfter === '' || bundleBefore !== bundleAfter) {
          return {
            ok: false,
            displayId: displayId,
            detail: `foreground_bundle_uncertain_or_changed:${bundleBefore}->${bundleAfter}`
          };
        }
        const catRes = await client.execShell(`cat ${remote}`, true, 20000);
        if (!catRes.ok || catRes.stdout.trim() === '') {
          return {
            ok: false,
            displayId: displayId,
            detail: `read_layout_failed:${catRes.detail}`
          };
        }
        return {
          ok: true,
          displayId: displayId,
          bundleName: bundleAfter,
          layoutJson: catRes.stdout,
          detail: 'ok'
        };
      } finally {
        await client.execShellIfConnected(`rm -f ${remote}`, 5000);
      }
    }

    if (req.action === 'screenCap') {
      const remote = makeTempPath('jpeg');
      try {
        const capCmd = displayId > 0
          ? `snapshot_display -i ${displayId} -f ${remote}`
          : `snapshot_display -f ${remote}`;
        const capRes = await client.execShell(capCmd, true, 20000);
        if (!capRes.ok) {
          return {
            ok: false,
            displayId: displayId,
            detail: `screencap_failed:${capRes.detail}`
          };
        }
        const b64Res = await client.execShell(`base64 ${remote}`, true, 25000);
        if (!b64Res.ok) {
          return {
            ok: false,
            displayId: displayId,
            detail: `read_screencap_failed:${b64Res.detail}`
          };
        }
        const cleanB64 = b64Res.stdout.replace(/\s+/g, '');
        if (cleanB64 === '') {
          return { ok: false, displayId: displayId, detail: 'empty_screencap_base64' };
        }
        let decoded: Uint8Array;
        try {
          decoded = this.b64.decodeSync(cleanB64);
        } catch (_e) {
          return { ok: false, displayId: displayId, detail: 'invalid_screencap_base64' };
        }
        if (!hasValidImageHeader(decoded)) {
          return { ok: false, displayId: displayId, detail: 'invalid_screencap_image_header' };
        }
        return {
          ok: true,
          displayId: displayId,
          imageBase64: cleanB64,
          detail: 'ok'
        };
      } finally {
        await client.execShellIfConnected(`rm -f ${remote}`, 5000);
      }
    }

    if (req.action === 'clickAt') {
      if (!isFiniteNonNeg(req.x) || !isFiniteNonNeg(req.y)) {
        return { ok: false, displayId: displayId, detail: 'invalid_coordinates' };
      }
      const x = Math.round(req.x as number);
      const y = Math.round(req.y as number);
      const res = await client.execShell(`uitest uiInput click ${x} ${y}`, false, 12000);
      return {
        ok: res.ok,
        displayId: displayId,
        detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail,
        uncertain: res.uncertain
      };
    }

    if (req.action === 'swipeBetween') {
      if (!isFiniteNonNeg(req.x) || !isFiniteNonNeg(req.y) || !isFiniteNonNeg(req.x2) || !isFiniteNonNeg(req.y2)) {
        return { ok: false, displayId: displayId, detail: 'invalid_coordinates' };
      }
      const x1 = Math.round(req.x as number);
      const y1 = Math.round(req.y as number);
      const x2 = Math.round(req.x2 as number);
      const y2 = Math.round(req.y2 as number);
      const rawSpeed = req.speed !== undefined ? req.speed : 600;
      if (typeof rawSpeed !== 'number' || !Number.isFinite(rawSpeed) || rawSpeed <= 0) {
        return { ok: false, displayId: displayId, detail: 'invalid_speed' };
      }
      const speed = Math.round(rawSpeed);
      const res = await client.execShell(`uitest uiInput swipe ${x1} ${y1} ${x2} ${y2} ${speed}`, false, 12000);
      return {
        ok: res.ok,
        displayId: displayId,
        detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail,
        uncertain: res.uncertain
      };
    }

    if (req.action === 'pressBack') {
      const res = await client.execShell('uitest uiInput keyEvent Back', false, 10000);
      return {
        ok: res.ok,
        displayId: displayId,
        detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail,
        uncertain: res.uncertain
      };
    }

    if (req.action === 'triggerKey') {
      if (typeof req.keyCode !== 'number' || !Number.isFinite(req.keyCode) || Math.round(req.keyCode) <= 0) {
        return { ok: false, displayId: displayId, detail: 'invalid_keyCode' };
      }
      const keyCode = Math.round(req.keyCode);
      const res = await client.execShell(`uitest uiInput keyEvent ${keyCode}`, false, 10000);
      return {
        ok: res.ok,
        displayId: displayId,
        detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail,
        uncertain: res.uncertain
      };
    }

    if (req.action === 'virtualDisplay') {
      const caps = await this.detectDisplays();
      if (!caps.wmMultiScreenEnable) {
        return {
          ok: false,
          displayId: displayId,
          capabilitiesJson: JSON.stringify(caps),
          detail: 'WM_MULTI_SCREEN_ENABLE_disabled_on_target'
        };
      }
      return {
        ok: false,
        displayId: displayId,
        capabilitiesJson: JSON.stringify(caps),
        detail: 'virtual_screen_creation_requires_token_shell_driver'
      };
    }

    if (req.action === 'releaseVirtualDisplay') {
      return {
        ok: true,
        displayId: displayId,
        detail: 'no_virtual_display_driver_bound'
      };
    }

    return {
      ok: false,
      displayId: displayId,
      detail: `unsupported_action:${req.action}`
    };
  }
}
