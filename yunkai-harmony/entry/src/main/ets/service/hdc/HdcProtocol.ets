import { util } from '@kit.ArkTS';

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

export const HANDSHAKE_BANNER: string = 'OHOS HDC';
export const HDC_VERSION: string = 'Ver: 3.2.0f';
export const HOST_DAEMON_SEP: string = '\f';
export const PAYLOAD_VCODE: number = 0x09;
export const DEVICE_DISPLAY_NAME: string = 'yunkai-direct';
export const MAX_HEAD_SIZE: number = 4096;
export const MAX_DATA_SIZE: number = 16 * 1024 * 1024;
export const MAX_READ_BUFFER_BYTES: number = 20 * 1024 * 1024;

const sharedEncoder: util.TextEncoder = new util.TextEncoder();
const sharedDecoder: util.TextDecoder = util.TextDecoder.create('utf-8');

const HEX_TABLE: string[] = [];
for (let b = 0; b < 256; b++) {
  HEX_TABLE.push(b.toString(16).padStart(2, '0'));
}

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

export interface ParsedExitSentinel {
  stdout: string;
  exitCode: number;
  found: boolean;
}

export function concatBytes(parts: Uint8Array[]): Uint8Array {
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

export function toExactBuffer(bytes: Uint8Array): ArrayBuffer {
  if (bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength) {
    return bytes.buffer as ArrayBuffer;
  }
  const copy = new Uint8Array(bytes.length);
  copy.set(bytes);
  return copy.buffer;
}

export function utf8Encode(text: string): Uint8Array {
  return sharedEncoder.encodeInto(text);
}

export function utf8Decode(bytes: Uint8Array): string {
  if (bytes.length === 0) {
    return '';
  }
  return sharedDecoder.decodeToString(bytes);
}

export function bytesToHex(bytes: Uint8Array): string {
  const parts: string[] = new Array<string>(bytes.length);
  for (let i = 0; i < bytes.length; i++) {
    parts[i] = HEX_TABLE[bytes[i]];
  }
  return parts.join('');
}

function varintSize(value: number): number {
  let v = value >>> 0;
  let size = 1;
  while (v >= 0x80) {
    v >>>= 7;
    size++;
  }
  return size;
}

function writeVarint(out: Uint8Array, offset: number, value: number): number {
  let v = value >>> 0;
  while (v >= 0x80) {
    out[offset++] = (v & 0x7f) | 0x80;
    v >>>= 7;
  }
  out[offset++] = v;
  return offset;
}

function encodeVarint(value: number): Uint8Array {
  const out = new Uint8Array(varintSize(value));
  writeVarint(out, 0, value);
  return out;
}

function pbVarint(fieldNo: number, value: number): Uint8Array {
  const tag = (fieldNo << 3) | 0;
  const out = new Uint8Array(varintSize(tag) + varintSize(value));
  const pos = writeVarint(out, 0, tag);
  writeVarint(out, pos, value);
  return out;
}

function pbBytes(fieldNo: number, data: Uint8Array): Uint8Array {
  const tag = (fieldNo << 3) | 2;
  const out = new Uint8Array(varintSize(tag) + varintSize(data.length) + data.length);
  let pos = writeVarint(out, 0, tag);
  pos = writeVarint(out, pos, data.length);
  out.set(data, pos);
  return out;
}

function pbString(fieldNo: number, text: string): Uint8Array {
  return pbBytes(fieldNo, utf8Encode(text));
}

function parseProto(buf: Uint8Array, start: number, end: number): ProtoField[] {
  const out: ProtoField[] = [];
  let i = start;
  while (i < end) {
    let tag = 0;
    let shift = 0;
    while (i < end) {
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
      while (i < end) {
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
      while (i < end) {
        const b = buf[i++];
        if (lenShift < 28) {
          len = (len | ((b & 0x7f) << lenShift)) >>> 0;
        }
        lenShift += 7;
        if ((b & 0x80) === 0) {
          break;
        }
      }
      if (i + len > end) {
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
    const tag = utf8Decode(rawBytes.subarray(offset, offset + 16)).trim();
    const lenText = utf8Decode(rawBytes.subarray(offset + 16, offset + 32)).trim();
    offset += 32;
    if (tag === '' || !/^\d+$/.test(lenText)) {
      break;
    }
    const valLen = parseInt(lenText, 10);
    if (offset + valLen > rawBytes.length) {
      break;
    }
    out.set(tag, utf8Decode(rawBytes.subarray(offset, offset + valLen)));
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
  const fields = parseProto(raw, 0, raw.length);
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

// Single-allocation frame encoder: header (11B) + protobuf head + payload in one contiguous Uint8Array.
export function encodeHdcFrame(channelId: number, commandFlag: number, payload: Uint8Array): Uint8Array {
  const protLen = 1 + varintSize(channelId) + 1 + varintSize(commandFlag) + 2 + 2;
  const out = new Uint8Array(11 + protLen + payload.length);
  out[0] = 0x48; // 'H'
  out[1] = 0x57; // 'W'
  out[2] = 0x00;
  out[3] = 0x00;
  out[4] = 0x01;
  out[5] = (protLen >>> 8) & 0xff;
  out[6] = protLen & 0xff;
  out[7] = (payload.length >>> 24) & 0xff;
  out[8] = (payload.length >>> 16) & 0xff;
  out[9] = (payload.length >>> 8) & 0xff;
  out[10] = payload.length & 0xff;
  let pos = 11;
  out[pos++] = 0x08; // field 1, varint
  pos = writeVarint(out, pos, channelId);
  out[pos++] = 0x10; // field 2, varint
  pos = writeVarint(out, pos, commandFlag);
  out[pos++] = 0x18; // field 3, varint
  out[pos++] = 0x00;
  out[pos++] = 0x20; // field 4, varint
  out[pos++] = PAYLOAD_VCODE;
  out.set(payload, pos);
  return out;
}

export function decodeHdcFrame(buf: Uint8Array, copyPayload: boolean = true): DecodedHdcFrame | null {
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
  let channelId = 0;
  let commandFlag = 0;
  let i = 11;
  const headEnd = 11 + headSize;
  while (i < headEnd) {
    let tag = 0;
    let shift = 0;
    while (i < headEnd) {
      const b = buf[i++];
      if (shift < 28) {
        tag = (tag | ((b & 0x7f) << shift)) >>> 0;
      }
      shift += 7;
      if ((b & 0x80) === 0) { break; }
    }
    const fieldNo = tag >>> 3;
    const wireType = tag & 0x07;
    if (wireType === 0) {
      let val = 0;
      let valShift = 0;
      while (i < headEnd) {
        const b = buf[i++];
        if (valShift < 28) {
          val = (val | ((b & 0x7f) << valShift)) >>> 0;
        }
        valShift += 7;
        if ((b & 0x80) === 0) { break; }
      }
      if (fieldNo === 1) { channelId = val; }
      else if (fieldNo === 2) { commandFlag = val; }
    } else if (wireType === 2) {
      let len = 0;
      let lenShift = 0;
      while (i < headEnd) {
        const b = buf[i++];
        if (lenShift < 28) {
          len = (len | ((b & 0x7f) << lenShift)) >>> 0;
        }
        lenShift += 7;
        if ((b & 0x80) === 0) { break; }
      }
      if (i + len > headEnd) {
        throw new Error(`proto_truncated_field_${fieldNo}`);
      }
      i += len;
    } else {
      throw new Error(`proto_unsupported_wire_type_${wireType}`);
    }
  }
  return {
    channelId: channelId,
    commandFlag: commandFlag,
    payload: copyPayload ? buf.slice(headEnd, total) : buf.subarray(headEnd, total),
    consumedBytes: total
  };
}

// O(1) tail scan for shell exit sentinel (replaces full-string RegExp compile & scan).
export function parseExitSentinel(rawOut: string, marker: string): ParsedExitSentinel {
  const n = rawOut.length;
  let end = n;
  if (end > 0 && rawOut.charCodeAt(end - 1) === 0x0A) { end--; }
  if (end > 0 && rawOut.charCodeAt(end - 1) === 0x0D) { end--; }
  let digitStart = end;
  while (digitStart > 0) {
    const c = rawOut.charCodeAt(digitStart - 1);
    if (c < 0x30 || c > 0x39) { break; }
    digitStart--;
  }
  if (digitStart === end || digitStart === 0 || rawOut.charCodeAt(digitStart - 1) !== 0x3D) {
    return { stdout: rawOut, exitCode: -1, found: false };
  }
  const markerEnd = digitStart - 1;
  const markerStart = markerEnd - marker.length;
  if (markerStart < 0 || !rawOut.startsWith(marker, markerStart)) {
    return { stdout: rawOut, exitCode: -1, found: false };
  }
  let cleanEnd = markerStart;
  if (markerStart > 0) {
    const prev = rawOut.charCodeAt(markerStart - 1);
    if (prev !== 0x0A) {
      return { stdout: rawOut, exitCode: -1, found: false };
    }
    cleanEnd = markerStart - 1;
    if (cleanEnd > 0 && rawOut.charCodeAt(cleanEnd - 1) === 0x0D) {
      cleanEnd--;
    }
  }
  let exitCode = 0;
  for (let i = digitStart; i < end; i++) {
    exitCode = exitCode * 10 + (rawOut.charCodeAt(i) - 0x30);
  }
  return {
    stdout: rawOut.slice(0, cleanEnd),
    exitCode: exitCode,
    found: true
  };
}
