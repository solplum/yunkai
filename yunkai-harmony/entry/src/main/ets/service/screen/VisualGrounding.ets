import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { ChatMsg, ContentPart } from '../../model/Types';
import { LlmClient, ModelRole } from '../LlmClient';
import { DriverRect, ScreenDriverNode } from '../protocol/Protocols';
import { AvScreenCaptureService } from './AvScreenCaptureService';
import { FrameLumaGrid } from './FrameLumaGrid';
import { PrivacyScreenGate } from './PrivacyScreenGate';

export interface VisualGroundingResult {
  ok: boolean;
  blocked: boolean;
  reason: string;
  verifiedCandidateIndex: number;
  confidence: number;
  annotatedRgba?: Uint8Array;
}

export interface VlmPickOutcome {
  index: number;
  confidence: number;
  reason: string;
}

interface ParsedVlmPick {
  index?: number;
  confidence?: number;
  reason?: string;
}

export class VisualGrounding {
  static drawRedBoxRgba(
    rgba: Uint8Array,
    width: number,
    height: number,
    rect: DriverRect,
    thickness: number = 3
  ): Uint8Array {
    const out = new Uint8Array(rgba.length);
    out.set(rgba);
    if (width <= 0 || height <= 0 || out.length < width * height * 4) {
      return out;
    }
    const left = Math.max(0, Math.min(width - 1, Math.round(rect.left)));
    const right = Math.max(left, Math.min(width - 1, Math.round(rect.right)));
    const top = Math.max(0, Math.min(height - 1, Math.round(rect.top)));
    const bottom = Math.max(top, Math.min(height - 1, Math.round(rect.bottom)));
    const t = Math.max(1, Math.min(12, Math.round(thickness)));

    for (let y = top; y <= bottom; y++) {
      for (let x = left; x <= right; x++) {
        const onTop = y < top + t;
        const onBottom = y > bottom - t;
        const onLeft = x < left + t;
        const onRight = x > right - t;
        if (onTop || onBottom || onLeft || onRight) {
          const idx = (y * width + x) * 4;
          out[idx] = 255;
          out[idx + 1] = 45;
          out[idx + 2] = 45;
          out[idx + 3] = 255;
        }
      }
    }
    return out;
  }

  static async rgbaToJpegBase64(rgba: Uint8Array, width: number, height: number): Promise<string> {
    const buf = new ArrayBuffer(rgba.byteLength);
    new Uint8Array(buf).set(rgba);
    const opts: image.InitializationOptions = {
      size: { width: width, height: height },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    };
    const pm: image.PixelMap = await image.createPixelMap(buf, opts);
    try {
      const packer: image.ImagePacker = image.createImagePacker();
      try {
        const jpegBuf: ArrayBuffer = await packer.packing(pm, { format: 'image/jpeg', quality: 82 });
        return new util.Base64Helper().encodeToStringSync(new Uint8Array(jpegBuf));
      } finally {
        try {
          await packer.release();
        } catch (_e) {
          // Do not mask PixelMap release on packer release failure.
        }
      }
    } finally {
      try {
        await pm.release();
      } catch (_e) {
        // Ignore duplicate release error.
      }
    }
  }

  static async verifyCandidateWithVlm(
    gate: PrivacyScreenGate,
    rgba: Uint8Array,
    width: number,
    height: number,
    candidates: ScreenDriverNode[],
    targetQuery: string,
    llm: LlmClient | null,
    fakeVlmPick?: (b64: string, annotated: Uint8Array, prompt: string) => Promise<string>,
    captureService?: AvScreenCaptureService
  ): Promise<VisualGroundingResult> {
    const startGen = gate.getGeneration();
    if (!VisualGrounding.isEgressAllowed(gate, startGen, captureService)) {
      return {
        ok: false,
        blocked: true,
        reason: `privacy_gate_blocked:${gate.getState()}:${gate.getLastReason()}`,
        verifiedCandidateIndex: -1,
        confidence: 0
      };
    }

    const luma = FrameLumaGrid.computeRgbaLumaGrid(rgba, width, height);
    if (FrameLumaGrid.isMostlyBlack(luma)) {
      return {
        ok: false,
        blocked: true,
        reason: 'black_frame_blocked_before_vlm',
        verifiedCandidateIndex: -1,
        confidence: 0
      };
    }

    if (candidates.length === 0) {
      return {
        ok: false,
        blocked: false,
        reason: 'no_candidates',
        verifiedCandidateIndex: -1,
        confidence: 0
      };
    }

    let annotated = new Uint8Array(rgba.length);
    annotated.set(rgba);
    const maxDraw = Math.min(candidates.length, 6);
    for (let i = 0; i < maxDraw; i++) {
      annotated = VisualGrounding.drawRedBoxRgba(annotated, width, height, candidates[i].bounds, 3);
    }

    if (llm === null && fakeVlmPick === undefined) {
      return {
        ok: false,
        blocked: false,
        reason: 'vlm_client_unavailable',
        verifiedCandidateIndex: -1,
        confidence: 0,
        annotatedRgba: annotated
      };
    }

    const b64 = fakeVlmPick !== undefined ? '' : await VisualGrounding.rgbaToJpegBase64(annotated, width, height);

    // Re-check privacy state & generation right before network egress (encode step yields across awaits).
    if (!VisualGrounding.isEgressAllowed(gate, startGen, captureService)) {
      return {
        ok: false,
        blocked: true,
        reason: `privacy_revoked_before_dispatch:${gate.getState()}:${gate.getLastReason()}`,
        verifiedCandidateIndex: -1,
        confidence: 0
      };
    }

    const candDesc: string[] = [];
    for (let i = 0; i < maxDraw; i++) {
      const c = candidates[i];
      candDesc.push(`[${i}] "${c.text}" @(${c.cx},${c.cy})`);
    }
    const prompt =
      `屏幕截图已用红框标出候选控件。\n用户目标：${targetQuery}\n候选：\n${candDesc.join('\n')}\n` +
      `请只返回 JSON：{"index": 选中的编号或-1, "confidence": 0到1小数, "reason": "简短原因"}`;

    let rawResp = '';
    if (fakeVlmPick !== undefined) {
      rawResp = await fakeVlmPick(b64, annotated, prompt);
    } else if (llm !== null) {
      const parts: ContentPart[] = [
        { type: 'text', text: prompt },
        { type: 'image_url', image_url: { url: `data:image/jpeg;base64,${b64}` } }
      ];
      const msg: ChatMsg = { role: 'user', content: prompt, content_parts: parts };
      const reply = await llm.chatMessageForRole(ModelRole.VISION, [msg], null);
      rawResp = reply.content;
    }

    // Discard stale reply if privacy state changed while waiting for VLM response.
    if (!VisualGrounding.isEgressAllowed(gate, startGen, captureService)) {
      return {
        ok: false,
        blocked: true,
        reason: `privacy_revoked_during_vlm:${gate.getState()}:${gate.getLastReason()}`,
        verifiedCandidateIndex: -1,
        confidence: 0
      };
    }

    const parsed = VisualGrounding.parseVlmResponse(rawResp, maxDraw);
    return {
      ok: parsed.index >= 0,
      blocked: false,
      reason: parsed.reason,
      verifiedCandidateIndex: parsed.index,
      confidence: parsed.confidence,
      annotatedRgba: annotated
    };
  }

  private static isEgressAllowed(
    gate: PrivacyScreenGate,
    expectedGen: number,
    captureService?: AvScreenCaptureService
  ): boolean {
    if (!gate.canSendFrameToVlm(expectedGen)) {
      return false;
    }
    if (captureService !== undefined && !captureService.canDispatchEgress(expectedGen)) {
      return false;
    }
    return true;
  }

  static parseVlmResponse(raw: string, candidateCount: number): VlmPickOutcome {
    const m = /\{[\s\S]*\}/.exec(raw);
    if (m === null) {
      return { index: -1, confidence: 0, reason: 'unparseable_vlm_reply' };
    }
    try {
      const obj = JSON.parse(m[0]) as ParsedVlmPick;
      const idx = typeof obj.index === 'number' ? Math.floor(obj.index) : -1;
      const conf = typeof obj.confidence === 'number' ? Math.max(0, Math.min(1, obj.confidence)) : 0;
      const reason = typeof obj.reason === 'string' ? obj.reason : '';
      if (idx < 0 || idx >= candidateCount) {
        return { index: -1, confidence: conf, reason: reason !== '' ? reason : 'index_out_of_range' };
      }
      return { index: idx, confidence: conf, reason: reason !== '' ? reason : 'verified' };
    } catch (_e) {
      return { index: -1, confidence: 0, reason: 'invalid_vlm_json' };
    }
  }
}
