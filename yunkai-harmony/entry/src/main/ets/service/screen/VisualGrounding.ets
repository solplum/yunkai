import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { ChatMsg, ContentPart } from '../../model/Types';
import { LlmClient, ModelRole } from '../LlmClient';
import { sanitizeLlmErrorText } from '../llm/ModelAdapter';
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

export interface VlmElement {
  type: string;
  text: string;
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface FullScreenVlmResult {
  ok: boolean;
  reason: string;
  pageSummary: string;
  elements: VlmElement[];
  targetIndex: number;
}

interface ParsedVlmElement {
  type?: string;
  text?: string;
  x?: number;
  y?: number;
  w?: number;
  h?: number;
}

interface ParsedVlmPick {
  index?: number;
  confidence?: number;
  reason?: string;
}

export class VisualGrounding {
  static sanitizeVlmError(err: Object): string {
    let raw = '';
    if (err instanceof Error) {
      raw = err.message;
    } else {
      const obj = err as Record<string, Object>;
      const code = obj !== null && typeof obj === 'object' ? obj['code'] : undefined;
      const msg = obj !== null && typeof obj === 'object' ? obj['message'] : undefined;
      if (typeof code === 'number' || typeof msg === 'string') {
        raw = `code=${typeof code === 'number' ? String(code) : '?'} msg=${typeof msg === 'string' ? msg : ''}`;
      } else {
        raw = String(err);
      }
    }
    const noDataUri = raw
      .replace(/data:[^;\s,]+;base64,[A-Za-z0-9+/=_\-\r\n]+/gi, '[redacted-image-data]')
      .replace(/[A-Za-z0-9+/_-]{80,}={0,2}/g, '[redacted-base64]');
    const scrubbed = sanitizeLlmErrorText(noDataUri).replace(/[\r\n\t]+/g, ' ').trim();
    if (scrubbed === '') {
      return 'unknown_vlm_error';
    }
    return scrubbed.length > 200 ? scrubbed.slice(0, 200) : scrubbed;
  }

  static stripErrorPrefix(reason: string): string {
    if (reason.startsWith('vlm_http_error:')) {
      return reason.slice('vlm_http_error:'.length);
    }
    if (reason.startsWith('vlm_encode_error:')) {
      return reason.slice('vlm_encode_error:'.length);
    }
    return reason;
  }

  static drawRedBoxesRgba(
    rgba: Uint8Array,
    width: number,
    height: number,
    candidates: ScreenDriverNode[],
    maxDraw: number,
    thickness: number = 3
  ): Uint8Array {
    const out = new Uint8Array(rgba.length);
    out.set(rgba);
    if (width <= 0 || height <= 0 || out.length < width * height * 4) {
      return out;
    }
    const t = Math.max(1, Math.min(12, Math.round(thickness)));
    // Write 4 border strips directly via Uint32Array (0xFF2D2DFF little-endian RGBA = [255,45,45,255]).
    const u32 = out.byteOffset % 4 === 0 ? new Uint32Array(out.buffer, out.byteOffset, width * height) : null;
    const redPx = 0xff2d2dff;
    const drawCount = Math.min(maxDraw, candidates.length);
    for (let i = 0; i < drawCount; i++) {
      const rect = candidates[i].bounds;
      const left = Math.max(0, Math.min(width - 1, Math.round(rect.left)));
      const right = Math.max(left, Math.min(width - 1, Math.round(rect.right)));
      const top = Math.max(0, Math.min(height - 1, Math.round(rect.top)));
      const bottom = Math.max(top, Math.min(height - 1, Math.round(rect.bottom)));
      const topEnd = Math.min(bottom, top + t - 1);
      const botStart = Math.max(topEnd + 1, bottom - t + 1);
      const leftEnd = Math.min(right, left + t - 1);
      const rightStart = Math.max(leftEnd + 1, right - t + 1);

      if (u32 !== null) {
        for (let y = top; y <= topEnd; y++) {
          u32.fill(redPx, y * width + left, y * width + right + 1);
        }
        for (let y = botStart; y <= bottom; y++) {
          u32.fill(redPx, y * width + left, y * width + right + 1);
        }
        for (let y = topEnd + 1; y < botStart; y++) {
          const row = y * width;
          u32.fill(redPx, row + left, row + leftEnd + 1);
          u32.fill(redPx, row + rightStart, row + right + 1);
        }
      } else {
        for (let y = top; y <= topEnd; y++) {
          for (let x = left; x <= right; x++) {
            const idx = (y * width + x) * 4;
            out[idx] = 255; out[idx + 1] = 45; out[idx + 2] = 45; out[idx + 3] = 255;
          }
        }
        for (let y = botStart; y <= bottom; y++) {
          for (let x = left; x <= right; x++) {
            const idx = (y * width + x) * 4;
            out[idx] = 255; out[idx + 1] = 45; out[idx + 2] = 45; out[idx + 3] = 255;
          }
        }
        for (let y = topEnd + 1; y < botStart; y++) {
          const row = y * width;
          for (let x = left; x <= leftEnd; x++) {
            const idx = (row + x) * 4;
            out[idx] = 255; out[idx + 1] = 45; out[idx + 2] = 45; out[idx + 3] = 255;
          }
          for (let x = rightStart; x <= right; x++) {
            const idx = (row + x) * 4;
            out[idx] = 255; out[idx + 1] = 45; out[idx + 2] = 45; out[idx + 3] = 255;
          }
        }
      }
    }
    return out;
  }

  static drawRedBoxRgba(
    rgba: Uint8Array,
    width: number,
    height: number,
    rect: DriverRect,
    thickness: number = 3
  ): Uint8Array {
    const single: ScreenDriverNode = {
      text: '', cls: '', bounds: rect, cx: 0, cy: 0,
      clickable: false, editable: false, focused: false, checked: false, selected: false, isPassword: false
    };
    return VisualGrounding.drawRedBoxesRgba(rgba, width, height, [single], 1, thickness);
  }

  static async rgbaToJpegBase64(rgba: Uint8Array, width: number, height: number): Promise<string> {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      rgba.length < width * height * 4) {
      throw new Error('invalid_frame_dimensions');
    }
    const maxEdge = 1024;
    const longest = Math.max(width, height);
    const scale = longest > maxEdge ? maxEdge / longest : 1;
    const dstW = Math.max(1, Math.round(width * scale));
    const dstH = Math.max(1, Math.round(height * scale));
    let buf: ArrayBuffer;
    if (dstW !== width || dstH !== height) {
      buf = new ArrayBuffer(dstW * dstH * 4);
      const dst32 = new Uint32Array(buf);
      const sxTable = new Int32Array(dstW);
      for (let dx = 0; dx < dstW; dx++) {
        sxTable[dx] = Math.min(width - 1, Math.floor((dx * width) / dstW));
      }
      if (rgba.byteOffset % 4 === 0 && rgba.byteLength >= width * height * 4) {
        const src32 = new Uint32Array(rgba.buffer, rgba.byteOffset, width * height);
        for (let dy = 0; dy < dstH; dy++) {
          const syRow = Math.min(height - 1, Math.floor((dy * height) / dstH)) * width;
          const dRow = dy * dstW;
          for (let dx = 0; dx < dstW; dx++) {
            dst32[dRow + dx] = src32[syRow + sxTable[dx]];
          }
        }
      } else {
        const dst8 = new Uint8Array(buf);
        for (let dy = 0; dy < dstH; dy++) {
          const syRow = Math.min(height - 1, Math.floor((dy * height) / dstH)) * width;
          const dRow = dy * dstW;
          for (let dx = 0; dx < dstW; dx++) {
            const sOff = (syRow + sxTable[dx]) * 4;
            const dOff = (dRow + dx) * 4;
            dst8[dOff] = rgba[sOff];
            dst8[dOff + 1] = rgba[sOff + 1];
            dst8[dOff + 2] = rgba[sOff + 2];
            dst8[dOff + 3] = rgba[sOff + 3];
          }
        }
      }
    } else if (rgba.byteOffset === 0 && rgba.byteLength === rgba.buffer.byteLength) {
      buf = rgba.buffer as ArrayBuffer;
    } else {
      buf = new ArrayBuffer(rgba.byteLength);
      new Uint8Array(buf).set(rgba);
    }
    const opts: image.InitializationOptions = {
      size: { width: dstW, height: dstH },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    };
    const pm: image.PixelMap = await image.createPixelMap(buf, opts);
    try {
      const packer: image.ImagePacker = image.createImagePacker();
      try {
        const jpegBuf: ArrayBuffer = await packer.packToData(pm, { format: 'image/jpeg', quality: 75 });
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

    const maxDraw = Math.min(candidates.length, 6);
    if (llm === null && fakeVlmPick === undefined) {
      return {
        ok: false,
        blocked: false,
        reason: 'vlm_client_unavailable',
        verifiedCandidateIndex: -1,
        confidence: 0
      };
    }
    const maxEdge = 1024;
    const longest = Math.max(width, height);
    const scaleX = longest > maxEdge ? maxEdge / longest : 1;
    const targetCount = Math.min(maxDraw, candidates.length);
    let annotated = rgba;
    if (targetCount > 0) {
      // Only draw boxes when needed; pure JPEG encode uses scaled ImageSource/PixelMap.
      annotated = VisualGrounding.drawRedBoxesRgba(rgba, width, height, candidates, targetCount, Math.max(4, Math.round(3 / scaleX)));
    }
    let b64 = '';
    if (fakeVlmPick === undefined) {
      try {
        b64 = await VisualGrounding.rgbaToJpegBase64(annotated, width, height);
      } catch (e) {
        const safeErr = VisualGrounding.sanitizeVlmError(e as Object);
        hilog.warn(0x0000, 'yunkai', 'vg verifyCandidateWithVlm encode err=%{public}s', safeErr);
        return {
          ok: false,
          blocked: false,
          reason: `vlm_encode_error:${safeErr}`,
          verifiedCandidateIndex: -1,
          confidence: 0
        };
      }
    }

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
    try {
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
    } catch (e) {
      const safeErr = VisualGrounding.sanitizeVlmError(e as Object);
      hilog.warn(0x0000, 'yunkai', 'vg verifyCandidateWithVlm http err=%{public}s', safeErr);
      return {
        ok: false,
        blocked: false,
        reason: `vlm_http_error:${safeErr}`,
        verifiedCandidateIndex: -1,
        confidence: 0
      };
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

  static parseFullScreenElements(raw: string, width: number, height: number, targetQuery: string = ''): FullScreenVlmResult {
    const start = raw.indexOf('[');
    const end = raw.lastIndexOf(']');
    if (start < 0 || end <= start) {
      return { ok: false, reason: 'unparseable_vlm_elements', pageSummary: '', elements: [], targetIndex: -1 };
    }
    const summary = raw.slice(0, start).trim().slice(0, 160);
    let arr: ParsedVlmElement[] = [];
    try {
      const parsed = JSON.parse(raw.slice(start, end + 1)) as ParsedVlmElement[];
      if (!Array.isArray(parsed)) {
        return { ok: false, reason: 'vlm_elements_not_array', pageSummary: summary, elements: [], targetIndex: -1 };
      }
      arr = parsed;
    } catch (_e) {
      return { ok: false, reason: 'invalid_vlm_elements_json', pageSummary: summary, elements: [], targetIndex: -1 };
    }
    const out: VlmElement[] = [];
    for (let i = 0; i < arr.length; i++) {
      const item = arr[i];
      if (typeof item.x !== 'number' || typeof item.y !== 'number' || !Number.isFinite(item.x) || !Number.isFinite(item.y)) {
        continue;
      }
      const x = Math.max(0, Math.min(width - 1, Math.round(item.x)));
      const y = Math.max(0, Math.min(height - 1, Math.round(item.y)));
      const w = typeof item.w === 'number' && Number.isFinite(item.w) && item.w > 0 ? Math.round(item.w) : 80;
      const h = typeof item.h === 'number' && Number.isFinite(item.h) && item.h > 0 ? Math.round(item.h) : 48;
      out.push({
        type: typeof item.type === 'string' && item.type !== '' ? item.type : '元素',
        text: typeof item.text === 'string' ? item.text.slice(0, 60) : '',
        x: x,
        y: y,
        w: w,
        h: h
      });
    }
    if (out.length === 0) {
      return { ok: false, reason: 'empty_vlm_elements', pageSummary: summary, elements: [], targetIndex: -1 };
    }
    let targetIndex = -1;
    const needle = targetQuery.trim().toLowerCase();
    if (needle !== '') {
      for (let i = 0; i < out.length; i++) {
        const label = out[i].text.trim().toLowerCase();
        if (label !== '' && (label === needle || label.includes(needle) || needle.includes(label))) {
          targetIndex = i;
          break;
        }
      }
    }
    return {
      ok: true,
      reason: 'vlm_full_screen_grounded',
      pageSummary: summary,
      elements: out,
      targetIndex: targetIndex
    };
  }

  static async locateElementsOnFullScreen(
    rgba: Uint8Array,
    width: number,
    height: number,
    targetQuery: string,
    llm: LlmClient | null,
    fakeVlmPick?: (b64: string, annotated: Uint8Array, prompt: string) => Promise<string>
  ): Promise<FullScreenVlmResult> {
    if (!Number.isInteger(width) || !Number.isInteger(height) || width <= 0 || height <= 0 ||
      rgba.length < width * height * 4) {
      return { ok: false, reason: 'invalid_frame_dimensions', pageSummary: '', elements: [], targetIndex: -1 };
    }
    if (llm === null && fakeVlmPick === undefined) {
      return { ok: false, reason: 'vlm_client_unavailable', pageSummary: '', elements: [], targetIndex: -1 };
    }
    const targetClause = targetQuery.trim() !== ''
      ? `\n重点定位目标：「${targetQuery.trim()}」，优先放在数组靠前位置。`
      : '';
    const maxEdge = 1024;
    const longest = Math.max(width, height);
    const encW = longest > maxEdge ? Math.max(1, Math.round((width * maxEdge) / longest)) : width;
    const encH = longest > maxEdge ? Math.max(1, Math.round((height * maxEdge) / longest)) : height;
    const prompt =
      `这是手机屏幕全屏截图（${encW} x ${encH} 像素）。请直接识别画面中所有可点击/可交互元素（按钮、图标、输入框、歌单、播放键、跳过/关闭、游戏控件等）。` +
      targetClause +
      `\n先用一句话概括页面，再输出 JSON 数组（不要 markdown 代码块），坐标一律使用当前图片像素坐标（范围 x:0..${encW} y:0..${encH}）：` +
      `\n[{"type":"按钮/图标/输入框/列表项","text":"可见文字或功能描述","x":中心x,"y":中心y,"w":宽,"h":高}]`;
    let b64 = '';
    if (fakeVlmPick === undefined) {
      try {
        b64 = await VisualGrounding.rgbaToJpegBase64(rgba, width, height);
      } catch (e) {
        const safeErr = VisualGrounding.sanitizeVlmError(e as Object);
        hilog.warn(0x0000, 'yunkai', 'vg locateElementsOnFullScreen encode err=%{public}s', safeErr);
        return { ok: false, reason: `vlm_encode_error:${safeErr}`, pageSummary: '', elements: [], targetIndex: -1 };
      }
    }
    hilog.info(0x0000, 'yunkai', 'vg locateElementsOnFullScreen %{public}dx%{public}d->%{public}dx%{public}d b64=%{public}d query=%{public}s',
      width, height, encW, encH, b64.length, targetQuery.trim());
    let rawResp = '';
    try {
      if (fakeVlmPick !== undefined) {
        rawResp = await fakeVlmPick(b64, rgba, prompt);
      } else if (llm !== null) {
        const parts: ContentPart[] = [
          { type: 'text', text: prompt },
          { type: 'image_url', image_url: { url: `data:image/jpeg;base64,${b64}` } }
        ];
        const msg: ChatMsg = { role: 'user', content: prompt, content_parts: parts };
        const reply = await llm.chatMessageForRole(ModelRole.VISION, [msg], null);
        rawResp = reply.content;
      }
    } catch (e) {
      const safeErr = VisualGrounding.sanitizeVlmError(e as Object);
      hilog.warn(0x0000, 'yunkai', 'vg locateElementsOnFullScreen http err=%{public}s', safeErr);
      return { ok: false, reason: `vlm_http_error:${safeErr}`, pageSummary: '', elements: [], targetIndex: -1 };
    }
    const parsed = VisualGrounding.parseFullScreenElements(rawResp, encW, encH, targetQuery);
    if (parsed.ok && (encW !== width || encH !== height)) {
      const sx = width / encW;
      const sy = height / encH;
      for (let i = 0; i < parsed.elements.length; i++) {
        const el = parsed.elements[i];
        el.x = Math.max(0, Math.min(width - 1, Math.round(el.x * sx)));
        el.y = Math.max(0, Math.min(height - 1, Math.round(el.y * sy)));
        el.w = Math.max(1, Math.round(el.w * sx));
        el.h = Math.max(1, Math.round(el.h * sy));
      }
    }
    hilog.info(0x0000, 'yunkai', 'vg locateElementsOnFullScreen ok=%{public}s count=%{public}d targetIndex=%{public}d reason=%{public}s',
      String(parsed.ok), parsed.elements.length, parsed.targetIndex, parsed.reason);
    return parsed;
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
