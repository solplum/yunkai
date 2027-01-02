import { common } from '@kit.AbilityKit';
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { HdcActionRequest, HdcActionResponse, HdcTransport } from './HdcTransport';
import { HdcDirectClient } from './HdcDirectClient';
import {
  InstalledAppEntry,
  extractMainAbilityName,
  hasValidImageBase64Header,
  isValidBundleName,
  parseDisplayIds,
  parseForegroundBundle,
  parseInstalledApps,
  shellQuote,
  stripAsciiWhitespace
} from './HdcTargetParsers';

export { InstalledAppEntry, extractMainAbilityName, parseInstalledApps };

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
const DUMP_SEP_AFTER: string = '__YK_DUMP_AFTER__';
const DUMP_SEP_JSON: string = '__YK_DUMP_JSON__';
const CAP_SEP_B64: string = '__YK_CAP_B64__';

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

function makeTempPath(ext: string): string {
  const nonce = Math.floor(Math.random() * 100000000).toString(16);
  return `${REMOTE_TMP_PREFIX}${Date.now().toString(16)}_${nonce}.${ext}`;
}

export function resolveHdcKeyEventCommand(keyCode: number): string {
  const code = Math.round(keyCode);
  const keyArg = (code === 1 || code === 3) ? 'Home' : `${code}`;
  return `uitest uiInput keyEvent ${keyArg}`;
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
        req.action === 'dumpLayout' || req.action === 'clickAt' || req.action === 'longPress' ||
        req.action === 'inputText' || req.action === 'swipeBetween' || req.action === 'pressBack' ||
        req.action === 'pressHome' || req.action === 'triggerKey'
      ) {
        return { ok: false, displayId: displayId, detail: 'multi_display_input_requires_ohos_uitest_driver' };
      }
    }

    if (req.action === 'dumpLayout') {
      const remote = makeTempPath('json');
      // Coalesce bundleBefore + dumpLayout + bundleAfter + cat + rm into ONE HDC shell round-trip (5 -> 1).
      const cmd = `aa dump -a; echo ""; echo "${DUMP_SEP_AFTER}"; uitest dumpLayout -p ${remote} && ` +
        `(aa dump -a || true) && echo "" && echo "${DUMP_SEP_JSON}" && cat ${remote}; _rc=$?; rm -f ${remote}; exit $_rc`;
      const res = await client.execShell(cmd, true, 25000);
      if (!res.ok) {
        return { ok: false, displayId: displayId, detail: `dumpLayout_failed:${res.detail}` };
      }
      const afterIdx = res.stdout.indexOf(DUMP_SEP_AFTER);
      const jsonIdx = afterIdx >= 0 ? res.stdout.indexOf(DUMP_SEP_JSON, afterIdx + DUMP_SEP_AFTER.length) : -1;
      if (afterIdx < 0 || jsonIdx <= afterIdx) {
        return { ok: false, displayId: displayId, detail: 'read_layout_failed:missing_sentinel' };
      }
      const beforeOut = res.stdout.slice(0, afterIdx);
      const afterOut = res.stdout.slice(afterIdx + DUMP_SEP_AFTER.length, jsonIdx);
      const layoutJson = res.stdout.slice(jsonIdx + DUMP_SEP_JSON.length).trim();
      if (layoutJson === '') {
        return { ok: false, displayId: displayId, detail: 'read_layout_failed:empty_layout' };
      }
      const bundleAfter = parseForegroundBundle(afterOut);
      const resolvedBundle = bundleAfter !== '' ? bundleAfter : parseForegroundBundle(beforeOut);
      return {
        ok: true,
        displayId: displayId,
        bundleName: resolvedBundle,
        layoutJson: layoutJson,
        detail: 'ok'
      };
    }

    if (req.action === 'screenCap') {
      const remote = makeTempPath('jpeg');
      const capCmd = displayId > 0
        ? `snapshot_display -i ${displayId} -f ${remote}`
        : `snapshot_display -f ${remote}`;
      // Coalesce snapshot + sentinel + base64 + cleanup into ONE HDC shell round-trip (3 -> 1).
      // Sentinel isolates base64 payload from any stdout/stderr banner printed by snapshot_display.
      const cmd = `${capCmd} && echo "" && echo "${CAP_SEP_B64}" && base64 ${remote}; _rc=$?; rm -f ${remote}; exit $_rc`;
      const b64Res = await client.execShell(cmd, true, 30000);
      if (!b64Res.ok) {
        return { ok: false, displayId: displayId, detail: `screencap_failed:${b64Res.detail}` };
      }
      const sepIdx = b64Res.stdout.indexOf(CAP_SEP_B64);
      if (sepIdx < 0) {
        return { ok: false, displayId: displayId, detail: 'screencap_missing_sentinel' };
      }
      const cleanB64 = stripAsciiWhitespace(b64Res.stdout.slice(sepIdx + CAP_SEP_B64.length));
      if (cleanB64 === '') {
        return { ok: false, displayId: displayId, detail: 'empty_screencap_base64' };
      }
      if (!hasValidImageBase64Header(cleanB64, this.b64)) {
        return { ok: false, displayId: displayId, detail: 'invalid_screencap_image_header' };
      }
      return { ok: true, displayId: displayId, imageBase64: cleanB64, detail: 'ok' };
    }

    if (req.action === 'clickAt') {
      if (!isFiniteNonNeg(req.x) || !isFiniteNonNeg(req.y)) {
        return { ok: false, displayId: displayId, detail: 'invalid_coordinates' };
      }
      const res = await client.execShell(`uitest uiInput click ${Math.round(req.x as number)} ${Math.round(req.y as number)}`, false, 12000);
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'swipeBetween') {
      if (!isFiniteNonNeg(req.x) || !isFiniteNonNeg(req.y) || !isFiniteNonNeg(req.x2) || !isFiniteNonNeg(req.y2)) {
        return { ok: false, displayId: displayId, detail: 'invalid_coordinates' };
      }
      const rawSpeed = req.speed !== undefined ? req.speed : 600;
      if (typeof rawSpeed !== 'number' || !Number.isFinite(rawSpeed) || rawSpeed <= 0) {
        return { ok: false, displayId: displayId, detail: 'invalid_speed' };
      }
      const res = await client.execShell(
        `uitest uiInput swipe ${Math.round(req.x as number)} ${Math.round(req.y as number)} ${Math.round(req.x2 as number)} ${Math.round(req.y2 as number)} ${Math.round(rawSpeed)}`,
        false, 12000
      );
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'longPress') {
      if (!isFiniteNonNeg(req.x) || !isFiniteNonNeg(req.y)) {
        return { ok: false, displayId: displayId, detail: 'invalid_coordinates' };
      }
      const res = await client.execShell(`uitest uiInput longClick ${Math.round(req.x as number)} ${Math.round(req.y as number)}`, false, 12000);
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'inputText') {
      const textVal = typeof req.text === 'string' ? req.text : '';
      if (textVal === '') {
        return { ok: false, displayId: displayId, detail: 'empty_text' };
      }
      const hasCoords = isFiniteNonNeg(req.x) && isFiniteNonNeg(req.y);
      const cmd = hasCoords
        ? `uitest uiInput inputText ${Math.round(req.x as number)} ${Math.round(req.y as number)} ${shellQuote(textVal)}`
        : `uitest uiInput text ${shellQuote(textVal)}`;
      const res = await client.execShell(cmd, false, 12000);
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'listApps') {
      const res = await client.execShell('bm dump -a', true, 15000);
      if (!res.ok) {
        return { ok: false, displayId: displayId, detail: res.detail !== '' ? res.detail : 'bm_dump_failed' };
      }
      const apps = parseInstalledApps(res.stdout);
      return { ok: true, displayId: displayId, appsJson: JSON.stringify(apps), detail: `count=${apps.length}` };
    }

    if (req.action === 'openApp') {
      const target = typeof req.bundleName === 'string' ? req.bundleName.trim() : '';
      if (!isValidBundleName(target)) {
        return { ok: false, displayId: displayId, detail: 'invalid_bundle_name' };
      }
      const dumpRes = await client.execShell(`bm dump -n ${target}`, true, 12000);
      const ability = dumpRes.ok ? extractMainAbilityName(dumpRes.stdout) : 'EntryAbility';
      const candidates: string[] = [ability];
      if (!candidates.includes('EntryAbility')) { candidates.push('EntryAbility'); }
      if (!candidates.includes('MainAbility')) { candidates.push('MainAbility'); }
      const isStartOk = (ok: boolean, stdout: string): boolean => ok && !/^\s*error:/im.test(stdout);
      let startRes = await client.execShell(`aa start -b ${target} -a ${candidates[0]}`, false, 12000);
      for (let i = 1; i < candidates.length && !isStartOk(startRes.ok, startRes.stdout); i++) {
        startRes = await client.execShell(`aa start -b ${target} -a ${candidates[i]}`, false, 12000);
      }
      if (!isStartOk(startRes.ok, startRes.stdout)) {
        startRes = await client.execShell(`aa start -b ${target}`, false, 12000);
      }
      return {
        ok: isStartOk(startRes.ok, startRes.stdout),
        displayId: displayId,
        bundleName: target,
        detail: startRes.stdout.trim() !== '' ? startRes.stdout.trim() : startRes.detail,
        uncertain: startRes.uncertain
      };
    }

    if (req.action === 'pressBack') {
      const res = await client.execShell('uitest uiInput keyEvent Back', false, 10000);
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'pressHome') {
      const res = await client.execShell(resolveHdcKeyEventCommand(1), false, 10000);
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'triggerKey') {
      if (typeof req.keyCode !== 'number' || !Number.isFinite(req.keyCode) || Math.round(req.keyCode) <= 0) {
        return { ok: false, displayId: displayId, detail: 'invalid_keyCode' };
      }
      const res = await client.execShell(resolveHdcKeyEventCommand(req.keyCode), false, 10000);
      return { ok: res.ok, displayId: displayId, detail: res.stdout.trim() !== '' ? res.stdout.trim() : res.detail, uncertain: res.uncertain };
    }

    if (req.action === 'virtualDisplay') {
      const caps = await this.detectDisplays();
      return {
        ok: false,
        displayId: displayId,
        capabilitiesJson: JSON.stringify(caps),
        detail: caps.wmMultiScreenEnable
          ? 'virtual_screen_creation_requires_token_shell_driver'
          : 'WM_MULTI_SCREEN_ENABLE_disabled_on_target'
      };
    }

    if (req.action === 'releaseVirtualDisplay') {
      return { ok: true, displayId: displayId, detail: 'no_virtual_display_driver_bound' };
    }

    return { ok: false, displayId: displayId, detail: `unsupported_action:${req.action}` };
  }
}
