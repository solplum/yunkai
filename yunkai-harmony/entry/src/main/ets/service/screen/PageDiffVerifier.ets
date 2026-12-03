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

function isVolatileSystemNode(n: ScreenDriverNode): boolean {
  if (n.cls === 'metaballNode') {
    return true;
  }
  // Ignore status-bar clock/battery ticks in top 120px so time progression cannot mask a no-effect click.
  if (n.bounds.bottom <= 120 && n.bounds.top >= 0) {
    const t = n.text.trim();
    if (/^\d{1,2}(?:,\s*:\s*,\s*\d{2}|:\d{2})?$/.test(t) || t === ':' || t === '100') {
      return true;
    }
  }
  return false;
}

function fnv1a64Hex(input: string): string {
  // Dual 32-bit FNV-1a lanes keep hashing ArkTS-strict without 64-bit BigInt serialization overhead.
  let h1 = 0x811c9dc5;
  let h2 = 0x9e3779b9;
  for (let i = 0; i < input.length; i++) {
    const c = input.charCodeAt(i);
    h1 ^= c;
    h1 = Math.imul(h1, 0x01000193) >>> 0;
    h2 ^= (c + i) & 0xffff;
    h2 = Math.imul(h2, 0x85ebca6b) >>> 0;
  }
  const s1 = h1.toString(16).padStart(8, '0');
  const s2 = h2.toString(16).padStart(8, '0');
  return `${s1}${s2}`;
}

export class PageDiffVerifier {
  static buildFingerprint(snap: ScreenDriverSnapshot, lumaGrid: number[] = []): PageFingerprint {
    const parts: string[] = [];
    const modals: string[] = [];
    for (let i = 0; i < snap.nodes.length; i++) {
      const n: ScreenDriverNode = snap.nodes[i];
      if (isVolatileSystemNode(n)) {
        continue;
      }
      parts.push(
        `${n.cls}|${n.text}|${n.bounds.left},${n.bounds.top},${n.bounds.right},${n.bounds.bottom}` +
        `|${n.clickable ? 1 : 0}${n.editable ? 1 : 0}${n.focused ? 1 : 0}${n.checked ? 1 : 0}${n.selected ? 1 : 0}`
      );
      if (PageDiffVerifier.isModalNode(n)) {
        const sig = `${n.cls}:${n.text}`;
        if (!modals.includes(sig)) {
          modals.push(sig);
        }
      }
    }
    const serialized = `${snap.bundleName}#${parts.length}#${parts.join(';')}`;
    return {
      bundleName: snap.bundleName,
      nodeCount: parts.length,
      nodeDigestHash: fnv1a64Hex(serialized),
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

    if (privacyGate.isHardwarePrivacyActive() ||
      privacyGate.getState() === 'KNOWN_SENSITIVE' ||
      OcrSpatialMerger.hasSensitiveContent(afterSnap.bundleName, afterSnap.nodes, [], userBlacklist) ||
      (afterLumaGrid.length > 0 && FrameLumaGrid.isMostlyBlack(afterLumaGrid))) {
      return {
        outcome: 'SECURE_BLOCKED',
        beforeHash: before.nodeDigestHash,
        afterHash: after.nodeDigestHash,
        lumaDiff: lumaDiff,
        detail: 'sensitive_or_black_screen_detected_after_step'
      };
    }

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
