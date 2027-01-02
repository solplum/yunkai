import { common } from '@kit.AbilityKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  AUTH_FAIL,
  AUTH_NONE,
  AUTH_OK,
  AUTH_PUBLICKEY,
  AUTH_SIGNATURE,
  CMD_KERNEL_CHANNEL_CLOSE,
  CMD_KERNEL_ECHO,
  CMD_KERNEL_ECHO_RAW,
  CMD_KERNEL_HANDSHAKE,
  CMD_UNITY_EXECUTE,
  DEVICE_DISPLAY_NAME,
  DecodedHdcFrame,
  HANDSHAKE_BANNER,
  HOST_DAEMON_SEP,
  HdcHandshakeMessage,
  bytesToHex,
  concatBytes,
  decodeHdcFrame,
  decodeHdcHandshake,
  encodeHdcFrame,
  encodeHdcHandshake,
  encodeHdcTlvBytes,
  parseExitSentinel,
  parseHdcTlv,
  parseHdcTlvBytes,
  toExactBuffer,
  utf8Decode,
  utf8Encode
} from './HdcProtocol';
import {
  HdcDirectKeyStore,
  HdcKeyMaterial,
  PREF_HDC_DIRECT_KEY,
  PREF_KEY_PRIV_ENC,
  PREF_KEY_PUB_PEM,
  formatHdcErr,
  resolveAppContext,
  signChallengePssSha512
} from './HdcDirectKeyStore';
import { ChunkedFrameReader } from './HdcFrameReader';

export {
  AUTH_FAIL,
  AUTH_NONE,
  AUTH_OK,
  AUTH_PUBLICKEY,
  AUTH_SIGNATURE,
  CMD_KERNEL_CHANNEL_CLOSE,
  CMD_KERNEL_ECHO,
  CMD_KERNEL_ECHO_RAW,
  CMD_KERNEL_HANDSHAKE,
  CMD_UNITY_EXECUTE,
  ChunkedFrameReader,
  DecodedHdcFrame,
  HdcDirectKeyStore,
  HdcHandshakeMessage,
  HdcKeyMaterial,
  PREF_HDC_DIRECT_KEY,
  PREF_KEY_PRIV_ENC,
  PREF_KEY_PUB_PEM,
  decodeHdcFrame,
  decodeHdcHandshake,
  encodeHdcFrame,
  encodeHdcHandshake,
  encodeHdcTlvBytes,
  parseExitSentinel,
  parseHdcTlv,
  parseHdcTlvBytes
};

const LOG_DOMAIN = 0x2026;
const LOG_TAG = 'HdcDirect';
const MAX_READ_FRAMES: number = 4096;
const IDLE_CLOSE_MS: number = 45000;

export interface HdcShellResult {
  ok: boolean;
  stdout: string;
  exitCode: number;
  uncertain: boolean;
  detail: string;
}

function generateSentinelNonce(): string {
  const blob = cryptoFramework.createRandom().generateRandomSync(8);
  return bytesToHex(blob.data);
}

export class HdcDirectClient {
  private static readonly sharedClients: Map<string, HdcDirectClient> = new Map<string, HdcDirectClient>();

  private readonly host: string;
  private readonly port: number;
  private readonly ctx: common.Context | null;
  private readonly timeoutMs: number;
  private readonly authWaitMs: number;
  private readonly b64: util.Base64Helper = new util.Base64Helper();
  private tcp: socket.TCPSocket | null = null;
  private reader: ChunkedFrameReader | null = null;
  private nextChannelId: number = 100;
  private opQueue: Promise<void> = Promise.resolve();
  private idleTimer: number = -1;

  constructor(
    host: string,
    port: number,
    ctx: common.Context | null,
    timeoutMs: number = 15000,
    authWaitMs: number = 15000
  ) {
    this.host = host.trim();
    this.port = port;
    this.ctx = ctx !== null ? resolveAppContext(ctx) : null;
    this.timeoutMs = timeoutMs > 0 ? timeoutMs : 15000;
    this.authWaitMs = authWaitMs > 0 ? authWaitMs : 15000;
  }

  static getShared(
    host: string,
    port: number,
    ctx: common.Context,
    timeoutMs: number = 15000,
    authWaitMs: number = 15000
  ): HdcDirectClient {
    const key = `${host.trim().toLowerCase()}:${port}`;
    const existing = HdcDirectClient.sharedClients.get(key);
    if (existing !== undefined) {
      return existing;
    }
    const created = new HdcDirectClient(host, port, ctx, timeoutMs, authWaitMs);
    HdcDirectClient.sharedClients.set(key, created);
    return created;
  }

  private clearIdleTimer(): void {
    if (this.idleTimer !== -1) {
      clearTimeout(this.idleTimer);
      this.idleTimer = -1;
    }
  }

  private scheduleIdleClose(): void {
    this.clearIdleTimer();
    this.idleTimer = setTimeout(() => {
      this.idleTimer = -1;
      void this.close();
    }, IDLE_CLOSE_MS);
  }

  private enqueue<T>(fn: () => Promise<T>): Promise<T> {
    this.clearIdleTimer();
    const next = this.opQueue.then(fn, fn);
    this.opQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  private async dropSession(): Promise<void> {
    this.clearIdleTimer();
    const oldTcp = this.tcp;
    this.tcp = null;
    this.reader = null;
    if (oldTcp !== null) {
      try {
        await oldTcp.close();
      } catch (_e) {
        // Ignore close failure on dead socket.
      }
    }
  }

  async close(): Promise<void> {
    await this.enqueue<void>(async (): Promise<void> => {
      await this.dropSession();
    });
  }

  private async ensureSession(): Promise<void> {
    if (this.tcp !== null && this.reader !== null && !this.reader.isDead()) {
      return;
    }
    await this.dropSession();
    if (this.ctx === null) {
      throw new Error('hdc_direct_context_missing');
    }

    const keyMat = await HdcDirectKeyStore.loadOrCreateKey(this.ctx);
    const tcp = socket.constructTCPSocketInstance();
    const reader = new ChunkedFrameReader();
    tcp.on('message', (info: socket.SocketMessageInfo) => {
      reader.push(new Uint8Array(info.message));
    });
    tcp.on('error', (err: BusinessError) => {
      reader.markError(formatHdcErr(err));
    });
    tcp.on('close', () => {
      reader.markClosed();
    });

    try {
      const connectTimeout = Math.min(4000, this.timeoutMs);
      await tcp.connect({
        address: { address: this.host, port: this.port, family: 1 },
        timeout: connectTimeout
      });

      const sessionId = 100000 + (Date.now() % 800000);
      const connectKey = `${this.host}:${this.port}`;

      const hs1 = encodeHdcHandshake(AUTH_NONE, sessionId, connectKey, encodeHdcTlvBytes('authtype', '1'));
      await tcp.send({ data: toExactBuffer(encodeHdcFrame(0, CMD_KERNEL_HANDSHAKE, hs1)) });
      const r1 = await reader.nextFrame(Math.min(5000, this.timeoutMs));
      if (r1.commandFlag !== CMD_KERNEL_HANDSHAKE) {
        throw new Error(`hdc_unexpected_handshake_cmd_${r1.commandFlag}`);
      }
      let curMsg = decodeHdcHandshake(r1.payload);
      if (curMsg.banner !== HANDSHAKE_BANNER) {
        throw new Error('hdc_invalid_banner');
      }

      let signatureStepCompleted = false;
      if (curMsg.authType === AUTH_PUBLICKEY) {
        const pubInfo = `${DEVICE_DISPLAY_NAME}${HOST_DAEMON_SEP}${keyMat.pubPem}`;
        const hs2 = encodeHdcHandshake(AUTH_PUBLICKEY, sessionId, connectKey, utf8Encode(pubInfo));
        await tcp.send({ data: toExactBuffer(encodeHdcFrame(0, CMD_KERNEL_HANDSHAKE, hs2)) });
        const r2 = await reader.nextFrame(this.authWaitMs);
        if (r2.commandFlag !== CMD_KERNEL_HANDSHAKE) {
          throw new Error(`hdc_unexpected_auth_step2_cmd_${r2.commandFlag}`);
        }
        curMsg = decodeHdcHandshake(r2.payload);
      }

      if (curMsg.authType === AUTH_SIGNATURE) {
        const sigBytes = await signChallengePssSha512(keyMat.priKey, curMsg.buf);
        const sigB64 = this.b64.encodeToStringSync(sigBytes).replace(/[\r\n]/g, '');
        const hs3 = encodeHdcHandshake(AUTH_SIGNATURE, sessionId, connectKey, utf8Encode(sigB64));
        await tcp.send({ data: toExactBuffer(encodeHdcFrame(0, CMD_KERNEL_HANDSHAKE, hs3)) });
        const r3 = await reader.nextFrame(Math.min(5000, this.timeoutMs));
        if (r3.commandFlag !== CMD_KERNEL_HANDSHAKE) {
          throw new Error(`hdc_unexpected_auth_step3_cmd_${r3.commandFlag}`);
        }
        signatureStepCompleted = true;
        curMsg = decodeHdcHandshake(r3.payload);
      }

      if (curMsg.authType === AUTH_FAIL) {
        throw new Error(`hdc_auth_failed:${utf8Decode(curMsg.buf)}`);
      }
      if (curMsg.authType !== AUTH_OK) {
        throw new Error(`hdc_unexpected_auth_type_${curMsg.authType}`);
      }
      if (!signatureStepCompleted) {
        throw new Error('hdc_auth_signature_required');
      }
      const authTlv = parseHdcTlvBytes(curMsg.buf);
      const daemonAuthStatus = (authTlv.get('daemonauthstatus') ?? '').trim().toUpperCase();
      if (daemonAuthStatus !== 'SUCCESS') {
        throw new Error(`hdc_auth_pending:${daemonAuthStatus !== '' ? daemonAuthStatus : 'MISSING'}`);
      }

      this.tcp = tcp;
      this.reader = reader;
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Authenticated session ready target=%{public}s:%{public}d', this.host, this.port);
    } catch (e) {
      try {
        await tcp.close();
      } catch (_ce) {
        // Ignore close failure during handshake unwind.
      }
      throw e as Error;
    }
  }

  private async runShellOnce(command: string, effectiveTimeoutMs: number): Promise<HdcShellResult> {
    const tcp = this.tcp;
    const reader = this.reader;
    if (tcp === null || reader === null) {
      return { ok: false, stdout: '', exitCode: -1, uncertain: false, detail: 'hdc_session_not_open' };
    }
    const channelId = this.nextChannelId++;
    const marker = `__YK_RC_${generateSentinelNonce()}__`;
    const wrapped = `( ${command} ); echo ""; echo "${marker}=$?"`;
    let sent = false;
    try {
      await tcp.send({ data: toExactBuffer(encodeHdcFrame(channelId, CMD_UNITY_EXECUTE, utf8Encode(wrapped))) });
      sent = true;
      const chunks: Uint8Array[] = [];
      const deadline = Date.now() + effectiveTimeoutMs;
      for (let i = 0; i < MAX_READ_FRAMES; i++) {
        const remaining = deadline - Date.now();
        if (remaining <= 0) {
          throw new Error(`hdc_shell_timeout_${effectiveTimeoutMs}ms`);
        }
        const rf = await reader.nextFrame(remaining);
        if (rf.channelId === 0 && rf.commandFlag === CMD_KERNEL_CHANNEL_CLOSE) {
          continue;
        }
        if (rf.channelId === channelId && (rf.commandFlag === CMD_KERNEL_ECHO_RAW || rf.commandFlag === CMD_KERNEL_ECHO)) {
          chunks.push(rf.payload);
          continue;
        }
        if (rf.channelId === channelId && rf.commandFlag === CMD_KERNEL_CHANNEL_CLOSE) {
          const rawOut = utf8Decode(chunks.length === 1 ? chunks[0] : concatBytes(chunks));
          const parsed = parseExitSentinel(rawOut, marker);
          if (!parsed.found) {
            return { ok: false, stdout: rawOut, exitCode: -1, uncertain: true, detail: 'hdc_missing_exit_sentinel' };
          }
          return {
            ok: parsed.exitCode === 0,
            stdout: parsed.stdout,
            exitCode: parsed.exitCode,
            uncertain: false,
            detail: parsed.exitCode === 0 ? 'ok' : `exit_${parsed.exitCode}`
          };
        }
      }
      throw new Error('hdc_shell_max_frames_exceeded');
    } catch (e) {
      await this.dropSession();
      return {
        ok: false,
        stdout: '',
        exitCode: -1,
        uncertain: sent,
        detail: formatHdcErr(e)
      };
    }
  }

  async execShellIfConnected(command: string, customTimeoutMs?: number): Promise<void> {
    const effectiveTimeout = customTimeoutMs !== undefined && customTimeoutMs > 0 ? customTimeoutMs : 5000;
    await this.enqueue<void>(async (): Promise<void> => {
      if (this.tcp === null || this.reader === null || this.reader.isDead()) {
        return;
      }
      await this.runShellOnce(command, effectiveTimeout);
      if (this.tcp !== null && this.reader !== null && !this.reader.isDead()) {
        this.scheduleIdleClose();
      }
    });
  }

  async execShell(command: string, retryOnDrop: boolean = false, customTimeoutMs?: number): Promise<HdcShellResult> {
    const effectiveTimeout = customTimeoutMs !== undefined && customTimeoutMs > 0 ? customTimeoutMs : this.timeoutMs;
    return await this.enqueue<HdcShellResult>(async (): Promise<HdcShellResult> => {
      try {
        await this.ensureSession();
      } catch (e) {
        return { ok: false, stdout: '', exitCode: -1, uncertain: false, detail: formatHdcErr(e) };
      }
      const first = await this.runShellOnce(command, effectiveTimeout);
      if (first.ok || !retryOnDrop || first.exitCode >= 0 || first.detail.includes('timeout')) {
        if (this.tcp !== null && this.reader !== null && !this.reader.isDead()) {
          this.scheduleIdleClose();
        }
        return first;
      }
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Retrying idempotent shell after drop: %{public}s', first.detail);
      try {
        await this.ensureSession();
      } catch (e) {
        return { ok: false, stdout: '', exitCode: -1, uncertain: false, detail: formatHdcErr(e) };
      }
      const second = await this.runShellOnce(command, effectiveTimeout);
      if (this.tcp !== null && this.reader !== null && !this.reader.isDead()) {
        this.scheduleIdleClose();
      }
      return second;
    });
  }
}
