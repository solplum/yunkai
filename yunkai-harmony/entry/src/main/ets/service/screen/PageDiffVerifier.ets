import { ScreenDriverNode, ScreenDriverSnapshot } from '../protocol/Protocols';
import { FrameLumaGrid } from './FrameLumaGrid';
import { OcrSpatialMerger } from './OcrSpatialMerger';
import { PrivacyScreenGate } from './PrivacyScreenGate';

export type StepVerifyOutcome = 'VERIFIED' | 'NO_EFFECT' | 'UNEXPECTED_OVERLAY' | 'SECURE_BLOCKED';

export interface PageFingerprint {
  bundleName: string;
  nodeCount: number;
  nodeDigestHash: string;
  lumaGrid: number[];
  modalSignatures: string[];
}

export interface StepVerifyResult {
  outcome: StepVerifyOutcome;
  beforeHash: string;
  afterHash: string;
  lumaDiff: number;
  detail: string;
}

const MODAL_PHRASES: string[] = [
  '仅在使用期间允许', '始终允许', '权限申请', '授权提示', '立即升级', '稍后再说'
];

const SPARSE_LUMA_DIFF_THRESHOLD: number = 0.03;

const CLOCK_RE: RegExp = /^\d{1,2}(?:,\s*:\s*,\s*\d{2}|:\d{2})?$/;

function isVolatileSystemNode(n: ScreenDriverNode): boolean {
  if (n.cls === 'metaballNode') {
    return true;
  }
  // Ignore status-bar clock/battery ticks in top 120px so time progression cannot mask a no-effect click.
  if (n.bounds.bottom <= 120 && n.bounds.top >= 0) {
    const t = n.text.trim();
    if (CLOCK_RE.test(t) || t === ':' || t === '100') {
      return true;
    }
  }
  return false;
}

class DualFnv1aHasher {
  private h1: number = 0x811c9dc5;
  private h2: number = 0x9e3779b9;
  private pos: number = 0;

  feedChar(c: number): void {
    this.h1 ^= c;
    this.h1 = Math.imul(this.h1, 0x01000193) >>> 0;
    this.h2 ^= (c + this.pos) & 0xffff;
    this.h2 = Math.imul(this.h2, 0x85ebca6b) >>> 0;
    this.pos++;
  }

  feedStr(s: string): void {
    for (let i = 0; i < s.length; i++) {
      this.feedChar(s.charCodeAt(i));
    }
  }

  feedInt(val: number): void {
    let v = val | 0;
    if (v < 0) {
      this.feedChar(0x2d);
      v = -v;
    }
    if (v === 0) {
      this.feedChar(0x30);
      return;
    }
    // Feed decimal digits directly (no string allocation).
    let div = 1;
    let tmp = v;
    while (tmp >= 10) {
      tmp = (tmp / 10) | 0;
      div *= 10;
    }
    while (div > 0) {
      const d = (v / div) | 0;
      this.feedChar(0x30 + d);
      v -= d * div;
      div = (div / 10) | 0;
    }
  }

  digestHex(): string {
    return this.h1.toString(16).padStart(8, '0') + this.h2.toString(16).padStart(8, '0');
  }
}

export class PageDiffVerifier {
  static buildFingerprint(snap: ScreenDriverSnapshot, lumaGrid: number[] = []): PageFingerprint {
    const modals: string[] = [];
    const hasher = new DualFnv1aHasher();
    hasher.feedStr(snap.bundleName);
    hasher.feedChar(0x23); // '#'
    let kept = 0;
    for (let i = 0; i < snap.nodes.length; i++) {
      const n: ScreenDriverNode = snap.nodes[i];
      if (isVolatileSystemNode(n)) {
        continue;
      }
      if (kept > 0) { hasher.feedChar(0x3b); } // ';'
      hasher.feedStr(n.cls);
      hasher.feedChar(0x7c); // '|'
      hasher.feedStr(n.text);
      hasher.feedChar(0x7c);
      hasher.feedInt(n.bounds.left);
      hasher.feedChar(0x2c); // ','
      hasher.feedInt(n.bounds.top);
      hasher.feedChar(0x2c);
      hasher.feedInt(n.bounds.right);
      hasher.feedChar(0x2c);
      hasher.feedInt(n.bounds.bottom);
      hasher.feedChar(0x7c);
      const flags = (n.clickable ? 16 : 0) | (n.editable ? 8 : 0) | (n.focused ? 4 : 0) |
        (n.checked ? 2 : 0) | (n.selected ? 1 : 0);
      hasher.feedInt(flags);
      kept++;
      if (PageDiffVerifier.isModalNode(n)) {
        const sig = `${n.cls}:${n.text}`;
        if (!modals.includes(sig)) {
          modals.push(sig);
        }
      }
    }
    hasher.feedChar(0x23);
    hasher.feedInt(kept);
    return {
      bundleName: snap.bundleName,
      nodeCount: kept,
      nodeDigestHash: hasher.digestHex(),
      lumaGrid: lumaGrid.slice(),
      modalSignatures: modals
    };
  }

  static isModalNode(node: ScreenDriverNode): boolean {
    if (node.cls === 'Dialog' || node.cls === 'CustomDialog' || node.cls === 'Popup' ||
      node.cls === 'AlertDialog' || node.cls === 'ActionSheet') {
      return true;
    }
    for (let i = 0; i < MODAL_PHRASES.length; i++) {
      if (node.text.includes(MODAL_PHRASES[i])) {
        return true;
      }
    }
    return false;
  }

  static verifyStep(
    before: PageFingerprint,
    afterSnap: ScreenDriverSnapshot,
    afterLumaGrid: number[],
    privacyGate: PrivacyScreenGate,
    expectedBundle?: string,
    userBlacklist?: Set<string>
  ): StepVerifyResult {
    const after = PageDiffVerifier.buildFingerprint(afterSnap, afterLumaGrid);
    const lumaDiff = (before.lumaGrid.length > 0 && after.lumaGrid.length === before.lumaGrid.length)
      ? FrameLumaGrid.gridDiffScore(before.lumaGrid, after.lumaGrid)
      : 0;

    // Detect newly introduced modal/permission popup that was not on the prior screen.
    for (let i = 0; i < after.modalSignatures.length; i++) {
      const sig = after.modalSignatures[i];
      if (!before.modalSignatures.includes(sig)) {
        return {
          outcome: 'UNEXPECTED_OVERLAY',
          beforeHash: before.nodeDigestHash,
          afterHash: after.nodeDigestHash,
          lumaDiff: lumaDiff,
          detail: `unexpected_overlay:${sig}`
        };
      }
    }

    if (expectedBundle !== undefined && expectedBundle !== '' &&
      after.bundleName !== '' && after.bundleName !== expectedBundle) {
      return {
        outcome: 'UNEXPECTED_OVERLAY',
        beforeHash: before.nodeDigestHash,
        afterHash: after.nodeDigestHash,
        lumaDiff: lumaDiff,
        detail: `unexpected_bundle_jump:${expectedBundle}->${after.bundleName}`
      };
    }

    const hashUnchanged = before.bundleName === after.bundleName && before.nodeDigestHash === after.nodeDigestHash;
    if (hashUnchanged) {
      // If page has no readable nodes, rely on 8x8 pixel luminance diff too.
      if (after.nodeCount === 0 && before.lumaGrid.length > 0 && lumaDiff >= SPARSE_LUMA_DIFF_THRESHOLD) {
        return {
          outcome: 'VERIFIED',
          beforeHash: before.nodeDigestHash,
          afterHash: after.nodeDigestHash,
          lumaDiff: lumaDiff,
          detail: `sparse_luma_changed:${lumaDiff.toFixed(3)}`
        };
      }
      return {
        outcome: 'NO_EFFECT',
        beforeHash: before.nodeDigestHash,
        afterHash: after.nodeDigestHash,
        lumaDiff: lumaDiff,
        detail: `no_ui_or_luma_change:${lumaDiff.toFixed(3)}`
      };
    }

    return {
      outcome: 'VERIFIED',
      beforeHash: before.nodeDigestHash,
      afterHash: after.nodeDigestHash,
      lumaDiff: lumaDiff,
      detail: 'ui_changed'
    };
  }
}
