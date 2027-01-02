import {
  DecodedHdcFrame,
  MAX_DATA_SIZE,
  MAX_HEAD_SIZE,
  MAX_READ_BUFFER_BYTES,
  decodeHdcFrame
} from './HdcProtocol';

interface ConsumedBytes {
  bytes: Uint8Array;
  owned: boolean;
}

// O(N) chunked TCP frame reader: inspects the 11-byte HDC header across chunk boundaries
// and copies/flattens payload bytes ONLY ONCE when a full frame has arrived.
export class ChunkedFrameReader {
  private chunks: Uint8Array[] = [];
  private headOffset: number = 0;
  private totalLen: number = 0;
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

  private peekByte(index: number): number {
    let rem = index + this.headOffset;
    for (let i = 0; i < this.chunks.length; i++) {
      const ch = this.chunks[i];
      if (rem < ch.length) {
        return ch[rem];
      }
      rem -= ch.length;
    }
    return 0;
  }

  private consumeBytes(count: number): ConsumedBytes {
    const first = this.chunks[0];
    const firstAvail = first.length - this.headOffset;
    if (firstAvail >= count) {
      const view = first.subarray(this.headOffset, this.headOffset + count);
      this.headOffset += count;
      this.totalLen -= count;
      if (this.headOffset >= first.length) {
        this.chunks.shift();
        this.headOffset = 0;
      }
      return { bytes: view, owned: false };
    }
    const out = new Uint8Array(count);
    let copied = 0;
    while (copied < count) {
      const ch = this.chunks[0];
      const avail = ch.length - this.headOffset;
      const take = Math.min(avail, count - copied);
      out.set(ch.subarray(this.headOffset, this.headOffset + take), copied);
      copied += take;
      this.headOffset += take;
      if (this.headOffset >= ch.length) {
        this.chunks.shift();
        this.headOffset = 0;
      }
    }
    this.totalLen -= count;
    return { bytes: out, owned: true };
  }

  tryPopFrame(): DecodedHdcFrame | null {
    if (this.totalLen < 11) {
      return null;
    }
    const b0 = this.peekByte(0);
    const b1 = this.peekByte(1);
    if (b0 !== 0x48 || b1 !== 0x57) {
      throw new Error('hdc_bad_frame_magic');
    }
    const headSize = ((this.peekByte(5) << 8) | this.peekByte(6)) >>> 0;
    const dataSize = (((this.peekByte(7) << 24) | (this.peekByte(8) << 16) |
      (this.peekByte(9) << 8) | this.peekByte(10)) >>> 0);
    if (headSize > MAX_HEAD_SIZE || dataSize > MAX_DATA_SIZE) {
      throw new Error(`hdc_frame_too_large:${headSize}/${dataSize}`);
    }
    const total = 11 + headSize + dataSize;
    if (this.totalLen < total) {
      return null;
    }
    const consumed = this.consumeBytes(total);
    return decodeHdcFrame(consumed.bytes, !consumed.owned);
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
