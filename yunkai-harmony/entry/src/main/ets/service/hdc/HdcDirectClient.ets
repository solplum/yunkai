import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HuksAesGcmSecretCipher, SecretCipher } from '../../store/SecretCipher';

const LOG_DOMAIN = 0x2026;
const LOG_TAG = 'HdcDirect';

export const PREF_HDC_DIRECT_KEY: string = 'yunkai_hdc_direct_key';
export const PREF_KEY_PRIV_ENC: string = 'privKeyEnc';
export const PREF_KEY_PUB_PEM: string = 'pubKeyPem';

const LEGACY_PROBE_PRIV_FILE: string = 'hdc_direct_probe_priv.der';
const LEGACY_PROBE_PUB_FILE: string = 'hdc_direct_probe_pub.pem';

export const CMD_KERNEL_HANDSHAKE: number = 1;
export const CMD_KERNEL_CHANNEL_CLOSE: number = 2;
export const CMD_KERNEL_ECHO: number = 9;
export const CMD_KERNEL_ECHO_RAW: number = 10;
export const CMD_UNITY_EXECUTE: number = 1001;

export const AUTH_NONE: number = 0;
export const AUTH_SIGNATURE: number = 2;
export const AUTH_PUBLICKEY: number = 3;
export const AUTH_OK: number = 4;
export const AUTH_FAIL: number = 5;

const HANDSHAKE_BANNER: string = 'OHOS HDC';
const HDC_VERSION: string = 'Ver: 3.2.0f';
const HOST_DAEMON_SEP: string = '\f';
const PAYLOAD_VCODE: number = 0x09;
const DEVICE_DISPLAY_NAME: string = 'yunkai-direct';
const MAX_READ_FRAMES: number = 4096;
const MAX_HEAD_SIZE: number = 4096;
const MAX_DATA_SIZE: number = 16 * 1024 * 1024;
const MAX_READ_BUFFER_BYTES: number = 20 * 1024 * 1024;
const IDLE_CLOSE_MS: number = 45000;

interface ProtoField {
  fieldNo: number;
  wireType: number;
  varintVal: number;
  bytesVal: Uint8Array;
}

export interface DecodedHdcFrame {
  channelId: number;
  commandFlag: number;
  payload: Uint8Array;
  consumedBytes: number;
}

export interface HdcHandshakeMessage {
  banner: string;
  authType: number;
  sessionId: number;
  connectKey: string;
  buf: Uint8Array;
  version: string;
}

export interface HdcKeyMaterial {
  priKey: cryptoFramework.PriKey;
  pubPem: string;
  reused: boolean;
}

export interface HdcShellResult {
  ok: boolean;
  stdout: string;
  exitCode: number;
  uncertain: boolean;
  detail: string;
}

function concatBytes(parts: Uint8Array[]): Uint8Array {
  let total = 0;
  for (let i = 0; i < parts.length; i++) {
    total += parts[i].length;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (let i = 0; i < parts.length; i++) {
    out.set(parts[i], offset);
    offset += parts[i].length;
  }
  return out;
}

function toExactBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(bytes.length);
  copy.set(bytes);
  return copy.buffer;
}

function utf8Encode(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

function utf8Decode(bytes: Uint8Array): string {
  if (bytes.length === 0) {
    return '';
  }
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}

function bytesToHex(bytes: Uint8Array): string {
  const chars = '0123456789abcdef';
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    const b = bytes[i];
    out += chars.charAt((b >> 4) & 0x0f);
    out += chars.charAt(b & 0x0f);
  }
  return out;
}

function encodeVarint(value: number): Uint8Array {
  const tmp: number[] = [];
  let v = value >>> 0;
  while (true) {
    const b = v & 0x7f;
    v = v >>> 7;
    if (v !== 0) {
      tmp.push(b | 0x80);
    } else {
      tmp.push(b);
      break;
    }
  }
  const out = new Uint8Array(tmp.length);
  for (let i = 0; i < tmp.length; i++) {
    out[i] = tmp[i];
  }
  return out;
}

function pbVarint(fieldNo: number, value: number): Uint8Array {
  return concatBytes([encodeVarint((fieldNo << 3) | 0), encodeVarint(value)]);
}

function pbBytes(fieldNo: number, data: Uint8Array): Uint8Array {
  return concatBytes([encodeVarint((fieldNo << 3) | 2), encodeVarint(data.length), data]);
}

function pbString(fieldNo: number, text: string): Uint8Array {
  return pbBytes(fieldNo, utf8Encode(text));
}

function parseProto(buf: Uint8Array): ProtoField[] {
  const out: ProtoField[] = [];
  let i = 0;
  while (i < buf.length) {
    let tag = 0;
    let shift = 0;
    while (i < buf.length) {
      const b = buf[i++];
      if (shift < 28) {
        tag = (tag | ((b & 0x7f) << shift)) >>> 0;
      }
      shift += 7;
      if ((b & 0x80) === 0) {
        break;
      }
    }
    const fieldNo = tag >>> 3;
    const wireType = tag & 0x07;
    if (wireType === 0) {
      let val = 0;
      let valShift = 0;
      while (i < buf.length) {
        const b = buf[i++];
        if (valShift < 28) {
          val = (val | ((b & 0x7f) << valShift)) >>> 0;
        }
        valShift += 7;
        if ((b & 0x80) === 0) {
          break;
        }
      }
      out.push({ fieldNo: fieldNo, wireType: wireType, varintVal: val, bytesVal: new Uint8Array(0) });
    } else if (wireType === 2) {
      let len = 0;
      let lenShift = 0;
      while (i < buf.length) {
        const b = buf[i++];
        if (lenShift < 28) {
          len = (len | ((b & 0x7f) << lenShift)) >>> 0;
        }
        lenShift += 7;
        if ((b & 0x80) === 0) {
          break;
        }
      }
      if (i + len > buf.length) {
        throw new Error(`proto_truncated_field_${fieldNo}`);
      }
      const slice = buf.slice(i, i + len);
      i += len;
      out.push({ fieldNo: fieldNo, wireType: wireType, varintVal: 0, bytesVal: slice });
    } else {
      throw new Error(`proto_unsupported_wire_type_${wireType}`);
    }
  }
  return out;
}

export function encodeHdcTlvBytes(tag: string, val: string): Uint8Array {
  const valBytes = utf8Encode(val);
  const paddedTag = tag.padEnd(16, ' ');
  const paddedLen = valBytes.length.toString().padEnd(16, ' ');
  return concatBytes([utf8Encode(paddedTag), utf8Encode(paddedLen), valBytes]);
}

export function parseHdcTlvBytes(rawBytes: Uint8Array): Map<string, string> {
  const out = new Map<string, string>();
  let offset = 0;
  while (offset + 32 <= rawBytes.length) {
    const tag = utf8Decode(rawBytes.slice(offset, offset + 16)).trim();
    const lenText = utf8Decode(rawBytes.slice(offset + 16, offset + 32)).trim();
    offset += 32;
    if (tag === '' || !/^\d+$/.test(lenText)) {
      break;
    }
    const valLen = parseInt(lenText, 10);
    if (offset + valLen > rawBytes.length) {
      break;
    }
    out.set(tag, utf8Decode(rawBytes.slice(offset, offset + valLen)));
    offset += valLen;
  }
  return out;
}

export function parseHdcTlv(raw: string): Map<string, string> {
  return parseHdcTlvBytes(utf8Encode(raw));
}

export function encodeHdcHandshake(
  authType: number,
  sessionId: number,
  connectKey: string,
  bufBytes: Uint8Array
): Uint8Array {
  return concatBytes([
    pbString(1, HANDSHAKE_BANNER),
    pbVarint(2, authType),
    pbVarint(3, sessionId),
    pbString(4, connectKey),
    pbBytes(5, bufBytes),
    pbString(6, HDC_VERSION)
  ]);
}

export function decodeHdcHandshake(raw: Uint8Array): HdcHandshakeMessage {
  const fields = parseProto(raw);
  const msg: HdcHandshakeMessage = {
    banner: '',
    authType: -1,
    sessionId: 0,
    connectKey: '',
    buf: new Uint8Array(0),
    version: ''
  };
  for (let i = 0; i < fields.length; i++) {
    const f = fields[i];
    if (f.fieldNo === 1 && f.wireType === 2) {
      msg.banner = utf8Decode(f.bytesVal);
    } else if (f.fieldNo === 2 && f.wireType === 0) {
      msg.authType = f.varintVal;
    } else if (f.fieldNo === 3 && f.wireType === 0) {
      msg.sessionId = f.varintVal;
    } else if (f.fieldNo === 4 && f.wireType === 2) {
      msg.connectKey = utf8Decode(f.bytesVal);
    } else if (f.fieldNo === 5 && f.wireType === 2) {
      msg.buf = f.bytesVal;
    } else if (f.fieldNo === 6 && f.wireType === 2) {
      msg.version = utf8Decode(f.bytesVal);
    }
  }
  return msg;
}

export function encodeHdcFrame(channelId: number, commandFlag: number, payload: Uint8Array): Uint8Array {
  const prot = concatBytes([
    pbVarint(1, channelId),
    pbVarint(2, commandFlag),
    pbVarint(3, 0),
    pbVarint(4, PAYLOAD_VCODE)
  ]);
  const head = new Uint8Array(11);
  head[0] = 0x48; // 'H'
  head[1] = 0x57; // 'W'
  head[2] = 0x00;
  head[3] = 0x00;
  head[4] = 0x01;
  head[5] = (prot.length >>> 8) & 0xff;
  head[6] = prot.length & 0xff;
  head[7] = (payload.length >>> 24) & 0xff;
  head[8] = (payload.length >>> 16) & 0xff;
  head[9] = (payload.length >>> 8) & 0xff;
  head[10] = payload.length & 0xff;
  return concatBytes([head, prot, payload]);
}

export function decodeHdcFrame(buf: Uint8Array): DecodedHdcFrame | null {
  if (buf.length < 11) {
    return null;
  }
  if (buf[0] !== 0x48 || buf[1] !== 0x57) {
    throw new Error('hdc_bad_frame_magic');
  }
  const headSize = ((buf[5] << 8) | buf[6]) >>> 0;
  const dataSize = (((buf[7] << 24) | (buf[8] << 16) | (buf[9] << 8) | buf[10]) >>> 0);
  if (headSize > MAX_HEAD_SIZE || dataSize > MAX_DATA_SIZE) {
    throw new Error(`hdc_frame_too_large:${headSize}/${dataSize}`);
  }
  const total = 11 + headSize + dataSize;
  if (buf.length < total) {
    return null;
  }
  const protFields = parseProto(buf.slice(11, 11 + headSize));
  let channelId = 0;
  let commandFlag = 0;
  for (let i = 0; i < protFields.length; i++) {
    const f = protFields[i];
    if (f.fieldNo === 1 && f.wireType === 0) {
      channelId = f.varintVal;
    } else if (f.fieldNo === 2 && f.wireType === 0) {
      commandFlag = f.varintVal;
    }
  }
  return {
    channelId: channelId,
    commandFlag: commandFlag,
    payload: buf.slice(11 + headSize, total),
    consumedBytes: total
  };
}

function formatSpkiPem(spkiDer: Uint8Array): string {
  const b64 = new util.Base64Helper().encodeToStringSync(spkiDer).replace(/[\r\n]/g, '');
  let body = '';
  for (let i = 0; i < b64.length; i += 64) {
    body += b64.slice(i, i + 64) + '\n';
  }
  return `-----BEGIN PUBLIC KEY-----\n${body}-----END PUBLIC KEY-----\n`;
}

async function readBinaryFile(path: string): Promise<Uint8Array> {
  const stat = await fs.stat(path);
  const file = await fs.open(path, fs.OpenMode.READ_ONLY);
  try {
    const buf = new ArrayBuffer(stat.size);
    const readLen = await fs.read(file.fd, buf);
    return new Uint8Array(buf.slice(0, readLen));
  } finally {
    await fs.close(file);
  }
}

async function unlinkIfExists(path: string): Promise<void> {
  try {
    if (await fs.access(path)) {
      await fs.unlink(path);
    }
  } catch (e) {
    hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to unlink legacy probe file: %{public}s', formatErr(e as Object));
  }
}

function formatErr(err: Object | null | undefined): string {
  if (err === null || err === undefined) {
    return 'unknown_error';
  }
  const be = err as BusinessError;
  if (typeof be.code === 'number') {
    return `code=${be.code}:${be.message}`;
  }
  const e = err as Error;
  if (typeof e.message === 'string' && e.message !== '') {
    return e.message;
  }
  return String(err);
}

function resolveAppContext(ctx: common.Context): common.Context {
  try {
    return ctx.getApplicationContext();
  } catch (_e) {
    return ctx;
  }
}

export class HdcDirectKeyStore {
  private static opQueue: Promise<void> = Promise.resolve();

  private static enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const next = HdcDirectKeyStore.opQueue.then(fn, fn);
    HdcDirectKeyStore.opQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  static async loadOrCreateKey(
    ctx: common.Context,
    cipher: SecretCipher = HuksAesGcmSecretCipher.instance
  ): Promise<HdcKeyMaterial> {
    const appCtx = resolveAppContext(ctx);
    return await HdcDirectKeyStore.enqueue<HdcKeyMaterial>(async (): Promise<HdcKeyMaterial> => {
      const p = await preferences.getPreferences(appCtx, PREF_HDC_DIRECT_KEY);
      const b64 = new util.Base64Helper();
      const generator = cryptoFramework.createAsyKeyGenerator('RSA3072|PRIMES_2');

      const storedPrivEnc = (await p.get(PREF_KEY_PRIV_ENC, '')) as string;
      const storedPubPem = (await p.get(PREF_KEY_PUB_PEM, '')) as string;
      if (storedPrivEnc !== '' && storedPubPem !== '') {
        const plainPrivB64 = await cipher.decryptOrNull(storedPrivEnc);
        if (plainPrivB64 === null || plainPrivB64 === '') {
          throw new Error('hdc_direct_key_decrypt_failed');
        }
        const privDer = b64.decodeSync(plainPrivB64);
        const pair = await generator.convertKey(null, { data: privDer });
        return { priKey: pair.priKey, pubPem: storedPubPem, reused: true };
      }
      if (storedPrivEnc !== '' && storedPubPem === '') {
        throw new Error('hdc_direct_key_pub_missing');
      }

      const legacyPrivPath = `${appCtx.filesDir}/${LEGACY_PROBE_PRIV_FILE}`;
      const legacyPubPath = `${appCtx.filesDir}/${LEGACY_PROBE_PUB_FILE}`;
      if ((await fs.access(legacyPrivPath)) && (await fs.access(legacyPubPath))) {
        const privDer = await readBinaryFile(legacyPrivPath);
        const pubPem = utf8Decode(await readBinaryFile(legacyPubPath));
        const pair = await generator.convertKey(null, { data: privDer });
        const privB64 = b64.encodeToStringSync(privDer).replace(/[\r\n]/g, '');
        const privEnc = await cipher.encrypt(privB64);
        await p.put(PREF_KEY_PRIV_ENC, privEnc);
        await p.put(PREF_KEY_PUB_PEM, pubPem);
        await p.flush();
        await unlinkIfExists(legacyPrivPath);
        await unlinkIfExists(legacyPubPath);
        hilog.info(LOG_DOMAIN, LOG_TAG, 'Migrated legacy probe keypair into HUKS Preferences');
        return { priKey: pair.priKey, pubPem: pubPem, reused: true };
      }
      // Remove orphaned plaintext private key if present without matching public PEM.
      if (await fs.access(legacyPrivPath)) {
        await unlinkIfExists(legacyPrivPath);
      }

      const pair = await generator.generateKeyPair();
      const spkiDer = pair.pubKey.getEncoded().data;
      const privDer = pair.priKey.getEncoded().data;
      const pubPem = formatSpkiPem(spkiDer);
      const privB64 = b64.encodeToStringSync(privDer).replace(/[\r\n]/g, '');
      const privEnc = await cipher.encrypt(privB64);
      await p.put(PREF_KEY_PRIV_ENC, privEnc);
      await p.put(PREF_KEY_PUB_PEM, pubPem);
      await p.flush();
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Generated and HUKS-sealed new RSA-3072 hdc direct keypair');
      return { priKey: pair.priKey, pubPem: pubPem, reused: false };
    });
  }
}

async function signChallengePssSha512(priKey: cryptoFramework.PriKey, token: Uint8Array): Promise<Uint8Array> {
  const signer = cryptoFramework.createSign('RSA3072|PSS|SHA512|MGF1_SHA512');
  signer.setSignSpec(cryptoFramework.SignSpecItem.PSS_SALT_LEN_NUM, 64);
  await signer.init(priKey);
  const blob = await signer.sign({ data: token });
  return blob.data;
}

class ChunkedFrameReader {
  private chunks: Uint8Array[] = [];
  private totalLen: number = 0;
  private flatBuf: Uint8Array = new Uint8Array(0);
  private closed: boolean = false;
  private errMsg: string = '';
  private notifyFn: (() => void) | null = null;

  push(chunk: Uint8Array): void {
    if (chunk.length === 0) {
      return;
    }
    if (this.totalLen + chunk.length > MAX_READ_BUFFER_BYTES) {
      this.markError('hdc_read_buffer_overflow');
      return;
    }
    this.chunks.push(chunk);
    this.totalLen += chunk.length;
    if (this.notifyFn !== null) {
      const fn = this.notifyFn;
      this.notifyFn = null;
      fn();
    }
  }

  markError(msg: string): void {
    this.errMsg = msg;
    if (this.notifyFn !== null) {
      const fn = this.notifyFn;
      this.notifyFn = null;
      fn();
    }
  }

  markClosed(): void {
    this.closed = true;
    if (this.notifyFn !== null) {
      const fn = this.notifyFn;
      this.notifyFn = null;
      fn();
    }
  }

  isDead(): boolean {
    return this.closed || this.errMsg !== '';
  }

  private compactIfReady(): void {
    if (this.chunks.length === 0) {
      return;
    }
    if (this.flatBuf.length > 0) {
      const all: Uint8Array[] = [this.flatBuf];
      for (let i = 0; i < this.chunks.length; i++) {
        all.push(this.chunks[i]);
      }
      this.flatBuf = concatBytes(all);
    } else {
      this.flatBuf = this.chunks.length === 1 ? this.chunks[0] : concatBytes(this.chunks);
    }
    this.chunks = [];
    this.totalLen = this.flatBuf.length;
  }

  private tryPopFrame(): DecodedHdcFrame | null {
    if (this.totalLen < 11) {
      return null;
    }
    this.compactIfReady();
    const frame = decodeHdcFrame(this.flatBuf);
    if (frame === null) {
      return null;
    }
    this.flatBuf = frame.consumedBytes >= this.flatBuf.length
      ? new Uint8Array(0)
      : this.flatBuf.slice(frame.consumedBytes);
    this.totalLen = this.flatBuf.length;
    return frame;
  }

  async nextFrame(timeoutMs: number): Promise<DecodedHdcFrame> {
    const deadline = Date.now() + timeoutMs;
    while (true) {
      const frame = this.tryPopFrame();
      if (frame !== null) {
        return frame;
      }
      if (this.errMsg !== '') {
        throw new Error(`socket_error:${this.errMsg}`);
      }
      if (this.closed) {
        throw new Error('socket_closed_eof');
      }
      const remaining = deadline - Date.now();
      if (remaining <= 0) {
        throw new Error(`frame_timeout_${timeoutMs}ms`);
      }
      await new Promise<void>((resolve) => {
        let settled = false;
        const wake = (): void => {
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            resolve();
          }
        };
        const timer = setTimeout(() => {
          if (!settled) {
            settled = true;
            if (this.notifyFn === wake) {
              this.notifyFn = null;
            }
            resolve();
          }
        }, remaining);
        this.notifyFn = wake;
      });
    }
  }
}

interface ParsedExitSentinel {
  stdout: string;
  exitCode: number;
  found: boolean;
}

export function parseExitSentinel(rawOut: string, marker: string): ParsedExitSentinel {
  const re = new RegExp(`(?:^|\\r?\\n)${marker}=(\\d+)\\r?\\n?$`);
  const m = re.exec(rawOut);
  if (m === null) {
    return { stdout: rawOut, exitCode: -1, found: false };
  }
  let clean = rawOut.slice(0, m.index);
  if (clean.endsWith('\r\n')) {
    clean = clean.slice(0, clean.length - 2);
  } else if (clean.endsWith('\n') || clean.endsWith('\r')) {
    clean = clean.slice(0, clean.length - 1);
  }
  return { stdout: clean, exitCode: parseInt(m[1], 10), found: true };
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
      reader.markError(formatErr(err));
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
          const rawOut = utf8Decode(concatBytes(chunks));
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
        detail: formatErr(e)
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
        return { ok: false, stdout: '', exitCode: -1, uncertain: false, detail: formatErr(e) };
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
        return { ok: false, stdout: '', exitCode: -1, uncertain: false, detail: formatErr(e) };
      }
      const second = await this.runShellOnce(command, effectiveTimeout);
      if (this.tcp !== null && this.reader !== null && !this.reader.isDead()) {
        this.scheduleIdleClose();
      }
      return second;
    });
  }
}
