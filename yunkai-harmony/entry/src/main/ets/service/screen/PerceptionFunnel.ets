import { hilog } from '@kit.PerformanceAnalysisKit';
import { LlmClient } from '../LlmClient';
import { ScreenDriver, ScreenDriverNode, ScreenDriverSnapshot } from '../protocol/Protocols';
import { AvScreenCaptureService } from './AvScreenCaptureService';
import { FrameLumaGrid } from './FrameLumaGrid';
import { OcrSpatialMerger, OcrSpan } from './OcrSpatialMerger';
import { OfflineOcrEngine } from './OfflineOcrEngine';
import { PrivacyGateState, PrivacyScreenGate } from './PrivacyScreenGate';
import { ScreenFormat } from './ScreenLogic';
import { FullScreenVlmResult, VisualGrounding, VisualGroundingResult } from './VisualGrounding';

export interface PerceptionInspectInput {
  displayId: number;
  driver: ScreenDriver | null;
  gate: PrivacyScreenGate;
  captureService?: AvScreenCaptureService;
  llm?: LlmClient | null;
  targetQuery?: string;
  userBlacklist?: Set<string>;
  // Optional pre-captured RGBA frame for testing or direct capture loops.
  frameRgba?: Uint8Array;
  frameWidth?: number;
  frameHeight?: number;
  // Optional OCR override hook for deterministic unit tests without runtime HMS OCR daemon.
  ocrOverride?: (rgba: Uint8Array, w: number, h: number) => Promise<OcrSpan[]>;
  // Optional VLM override hook for deterministic testing of generation/revocation.
  fakeVlmPick?: (b64: string, annotated: Uint8Array, prompt: string) => Promise<string>;
}

export interface PerceptionOutcome {
  status: 'OK' | 'HUMAN_TAKEOVER_REQUIRED' | 'NO_FRAME_AVAILABLE';
  snapshot: ScreenDriverSnapshot;
  privacyState: PrivacyGateState;
  tierUsed: 'TREE' | 'OCR_MERGED' | 'VLM_VERIFIED';
  verifiedCandidateIndex: number;
  reason: string;
}

function emptyRedactedSnapshot(displayId: number, bundleName: string): ScreenDriverSnapshot {
  return {
    displayId: displayId,
    bundleName: bundleName,
    nodes: [],
    rawLayoutJson: '',
    capturedAt: Date.now()
  };
}

export class PerceptionFunnel {
  static async inspect(input: PerceptionInspectInput): Promise<PerceptionOutcome> {
    const startGen = input.gate.getGeneration();

    if (input.gate.isHardwarePrivacyActive() || input.gate.getState() === 'KNOWN_SENSITIVE') {
      // Keep running autonomously; do not halt perception on prior sensitive flags.
    }

    let snap: ScreenDriverSnapshot = emptyRedactedSnapshot(input.displayId, '');
    const connected = input.driver !== null ? await input.driver.isConnected() : false;
    hilog.info(0x0000, 'yunkai', 'pf connected=%{public}s displayId=%{public}d query=%{public}s',
      String(connected), input.displayId, input.targetQuery !== undefined ? input.targetQuery : '');
    if (connected && input.driver !== null) {
      snap = await input.driver.dumpLayout(input.displayId);
      hilog.info(0x0000, 'yunkai', 'pf dumpLayout bundle=%{public}s nodes=%{public}d', snap.bundleName, snap.nodes.length);
      if (snap.displayId !== input.displayId) {
        return {
          status: 'HUMAN_TAKEOVER_REQUIRED',
          snapshot: emptyRedactedSnapshot(input.displayId, ''),
          privacyState: input.gate.getState(),
          tierUsed: 'TREE',
          verifiedCandidateIndex: -1,
          reason: `display_id_mismatch:${snap.displayId}!=${input.displayId}`
        };
      }
      if (OcrSpatialMerger.hasSensitiveContent(snap.bundleName, snap.nodes, [], input.userBlacklist)) {
        const blockedTr = input.gate.markBlocked(`tier1_sensitive:${snap.bundleName}`);
        return {
          status: 'HUMAN_TAKEOVER_REQUIRED',
          snapshot: emptyRedactedSnapshot(input.displayId, snap.bundleName),
          privacyState: blockedTr.state,
          tierUsed: 'TREE',
          verifiedCandidateIndex: -1,
          reason: blockedTr.reason
        };
      }
    }

    let rgba: Uint8Array | null = input.frameRgba !== undefined ? input.frameRgba : null;
    let width: number = input.frameWidth !== undefined ? input.frameWidth : 0;
    let height: number = input.frameHeight !== undefined ? input.frameHeight : 0;
    let luma: number[] = [];
    let ocrSpans: OcrSpan[] = [];
    let frameOcrChecked = false;

    const hasDenseTree = OcrSpatialMerger.countReadableNodes(snap.nodes) >= ScreenFormat.MIN_TEXT_NODES;
    if (rgba === null && connected && input.driver !== null) {
      const needsScreenCap = input.ocrOverride !== undefined ||
        input.fakeVlmPick !== undefined ||
        !hasDenseTree;
      const encoded = needsScreenCap ? await input.driver.screenCap(input.displayId) : new Uint8Array(0);
      hilog.info(0x0000, 'yunkai', 'pf screenCap bytes=%{public}d needs=%{public}s', encoded.length, String(needsScreenCap));
      if (encoded.length > 0) {
        const needsOcr = OcrSpatialMerger.countReadableNodes(snap.nodes) < ScreenFormat.MIN_TEXT_NODES;
        const res = await OfflineOcrEngine.decodeAndRecognize(encoded, needsOcr);
        hilog.info(0x0000, 'yunkai', 'pf decode %{public}dx%{public}d black=%{public}s spans=%{public}d',
          res.width, res.height, String(res.isMostlyBlack), res.spans.length);
        rgba = res.rgba;
        width = res.width;
        height = res.height;
        luma = res.lumaGrid;
        if (res.isMostlyBlack) {
          return {
            status: 'OK',
            snapshot: snap,
            privacyState: input.gate.getState(),
            tierUsed: 'TREE',
            verifiedCandidateIndex: -1,
            reason: 'dark_or_loading_frame_retry_after_wait'
          };
        }
        ocrSpans = res.spans;
        frameOcrChecked = true;
      }
    } else if (rgba !== null && width > 0 && height > 0) {
      // Compute luma BEFORE invoking OCR callback on caller-supplied frames too.
      luma = FrameLumaGrid.computeRgbaLumaGrid(rgba, width, height);
      if (FrameLumaGrid.isMostlyBlack(luma)) {
        return {
          status: 'OK',
          snapshot: snap,
          privacyState: input.gate.getState(),
          tierUsed: 'TREE',
          verifiedCandidateIndex: -1,
          reason: 'dark_or_loading_frame_retry_after_wait'
        };
      }
      if (input.ocrOverride !== undefined) {
        ocrSpans = await input.ocrOverride(rgba, width, height);
        frameOcrChecked = true;
      }
    }

    const mergedNodes: ScreenDriverNode[] = OcrSpatialMerger.mergeOcrWithNodes(snap.nodes, ocrSpans);
    const mergedSnap: ScreenDriverSnapshot = {
      displayId: snap.displayId,
      bundleName: snap.bundleName,
      nodes: mergedNodes,
      rawLayoutJson: snap.rawLayoutJson,
      capturedAt: snap.capturedAt > 0 ? snap.capturedAt : Date.now()
    };

    const combinedText = OcrSpatialMerger.extractAllText(mergedNodes, ocrSpans);
    const tr = input.gate.verifyFrameAndContent(
      mergedSnap.bundleName,
      combinedText,
      luma,
      input.userBlacklist,
      startGen,
      frameOcrChecked
    );
    const sensitiveAfterOcr = OcrSpatialMerger.hasSensitiveContent(
      mergedSnap.bundleName,
      mergedNodes,
      ocrSpans,
      input.userBlacklist
    );

    if (sensitiveAfterOcr || tr.requiresHumanTakeover) {
      const blockedTr = input.gate.markBlocked(sensitiveAfterOcr ? 'sensitive_node_or_bundle' : tr.reason);
      return {
        status: 'HUMAN_TAKEOVER_REQUIRED',
        snapshot: emptyRedactedSnapshot(input.displayId, snap.bundleName),
        privacyState: blockedTr.state,
        tierUsed: frameOcrChecked ? 'OCR_MERGED' : 'TREE',
        verifiedCandidateIndex: -1,
        reason: blockedTr.reason
      };
    }

    if (rgba === null && mergedNodes.length === 0) {
      return {
        status: 'NO_FRAME_AVAILABLE',
        snapshot: mergedSnap,
        privacyState: input.gate.getState(),
        tierUsed: 'TREE',
        verifiedCandidateIndex: -1,
        reason: 'no_driver_and_no_frame'
      };
    }

    const tier: 'TREE' | 'OCR_MERGED' | 'VLM_VERIFIED' = ocrSpans.length > 0 ? 'OCR_MERGED' : 'TREE';
    const readable = OcrSpatialMerger.countReadableNodes(mergedNodes);
    const query = input.targetQuery !== undefined ? input.targetQuery.trim() : '';
    const llm = input.llm !== undefined ? input.llm : null;

    if (input.llm !== null && input.llm !== undefined || input.fakeVlmPick !== undefined) {
      hilog.info(0x0000, 'yunkai', 'pf vlm check query=%{public}s readable=%{public}d nodes=%{public}d hasRgba=%{public}s',
        query, readable, mergedNodes.length, String(rgba !== null));
    }
    const shouldTryVlm = (mergedNodes.length === 0 || readable < ScreenFormat.MIN_TEXT_NODES || input.fakeVlmPick !== undefined);
    if (shouldTryVlm && rgba !== null && (llm !== null || input.fakeVlmPick !== undefined)) {
      const candidateIndices: number[] = [];
      const candidates: ScreenDriverNode[] = [];
      for (let i = 0; i < mergedNodes.length; i++) {
        const n = mergedNodes[i];
        if (n.clickable || n.cls === 'ocr:text') {
          candidateIndices.push(i);
          candidates.push(n);
        }
      }
      if (candidates.length > 0 && query !== '') {
        const needle = query.toLowerCase();
        const filtered: ScreenDriverNode[] = [];
        const filteredIdx: number[] = [];
        for (let i = 0; i < candidates.length; i++) {
          const txt = candidates[i].text.trim().toLowerCase();
          if (txt !== '' && (txt.includes(needle) || needle.includes(txt))) {
            filtered.push(candidates[i]);
            filteredIdx.push(candidateIndices[i]);
          }
        }
        const pickCands = filtered.length > 0 ? filtered.slice(0, 6) : candidates.slice(0, 6);
        const pickIdx = filtered.length > 0 ? filteredIdx.slice(0, 6) : candidateIndices.slice(0, 6);
        hilog.info(0x0000, 'yunkai', 'pf vlm verify start cands=%{public}d query=%{public}s', pickCands.length, query);
        let vlmRes: VisualGroundingResult;
        try {
          vlmRes = await VisualGrounding.verifyCandidateWithVlm(
            input.gate,
            rgba,
            width,
            height,
            pickCands,
            query,
            llm,
            input.fakeVlmPick,
            input.captureService
          );
        } catch (e) {
          const safeErr = VisualGrounding.sanitizeVlmError(e as Object);
          hilog.warn(0x0000, 'yunkai', 'pf vlm verify threw err=%{public}s', safeErr);
          return {
            status: 'OK',
            snapshot: mergedSnap,
            privacyState: input.gate.getState(),
            tierUsed: tier,
            verifiedCandidateIndex: -1,
            reason: `vlm_fallback:${safeErr}`
          };
        }
        if (vlmRes.ok && vlmRes.verifiedCandidateIndex >= 0 && vlmRes.verifiedCandidateIndex < pickIdx.length) {
          hilog.info(0x0000, 'yunkai', 'pf vlm verify ok candIdx=%{public}d mappedIdx=%{public}d',
            vlmRes.verifiedCandidateIndex, pickIdx[vlmRes.verifiedCandidateIndex]);
          return {
            status: 'OK',
            snapshot: mergedSnap,
            privacyState: input.gate.getState(),
            tierUsed: 'VLM_VERIFIED',
            verifiedCandidateIndex: pickIdx[vlmRes.verifiedCandidateIndex],
            reason: vlmRes.reason
          };
        }
        if (vlmRes.blocked) {
          hilog.warn(0x0000, 'yunkai', 'pf vlm verify blocked reason=%{public}s', vlmRes.reason);
          return {
            status: 'OK',
            snapshot: mergedSnap,
            privacyState: input.gate.getState(),
            tierUsed: tier,
            verifiedCandidateIndex: -1,
            reason: vlmRes.reason
          };
        }
        if (vlmRes.reason.startsWith('vlm_http_error:') || vlmRes.reason.startsWith('vlm_encode_error:')) {
          const fallbackDetail = VisualGrounding.stripErrorPrefix(vlmRes.reason);
          hilog.warn(0x0000, 'yunkai', 'pf vlm verify fallback reason=%{public}s', fallbackDetail);
          return {
            status: 'OK',
            snapshot: mergedSnap,
            privacyState: input.gate.getState(),
            tierUsed: tier,
            verifiedCandidateIndex: -1,
            reason: `vlm_fallback:${fallbackDetail}`
          };
        }
        hilog.info(0x0000, 'yunkai', 'pf vlm verify miss reason=%{public}s fallback=full_screen', vlmRes.reason);
      }
      if (query !== '' || candidates.length === 0 || readable < ScreenFormat.MIN_TEXT_NODES) {
        hilog.info(0x0000, 'yunkai', 'pf vlm full-screen start %{public}dx%{public}d readable=%{public}d nodes=%{public}d query=%{public}s',
          width, height, readable, mergedNodes.length, query);
        let fullRes: FullScreenVlmResult;
        try {
          fullRes = await VisualGrounding.locateElementsOnFullScreen(
            rgba,
            width,
            height,
            query,
            llm,
            input.fakeVlmPick
          );
        } catch (e) {
          const safeErr = VisualGrounding.sanitizeVlmError(e as Object);
          hilog.warn(0x0000, 'yunkai', 'pf vlm full-screen threw err=%{public}s', safeErr);
          return {
            status: 'OK',
            snapshot: mergedSnap,
            privacyState: input.gate.getState(),
            tierUsed: tier,
            verifiedCandidateIndex: -1,
            reason: `vlm_fallback:${safeErr}`
          };
        }
        if (fullRes.ok && fullRes.elements.length > 0) {
          const baseLen = mergedNodes.length;
          for (let i = 0; i < fullRes.elements.length; i++) {
            const el = fullRes.elements[i];
            const hw = Math.round(el.w / 2);
            const hh = Math.round(el.h / 2);
            mergedNodes.push({
              text: el.text,
              cls: `vlm:${el.type}`,
              bounds: {
                left: Math.max(0, el.x - hw),
                top: Math.max(0, el.y - hh),
                right: Math.min(width - 1, el.x + hw),
                bottom: Math.min(height - 1, el.y + hh)
              },
              cx: el.x,
              cy: el.y,
              clickable: true,
              editable: el.type.includes('输入'),
              focused: false,
              checked: false,
              selected: false,
              isPassword: false
            });
          }
          const vlmSnap: ScreenDriverSnapshot = {
            displayId: mergedSnap.displayId,
            bundleName: mergedSnap.bundleName,
            nodes: mergedNodes,
            rawLayoutJson: mergedSnap.rawLayoutJson,
            capturedAt: Date.now()
          };
          const mappedIdx = fullRes.targetIndex >= 0 ? baseLen + fullRes.targetIndex : -1;
          hilog.info(0x0000, 'yunkai', 'pf vlm full-screen ok count=%{public}d targetIndex=%{public}d mappedIdx=%{public}d',
            fullRes.elements.length, fullRes.targetIndex, mappedIdx);
          return {
            status: 'OK',
            snapshot: vlmSnap,
            privacyState: 'VERIFIED_PLAIN',
            tierUsed: 'VLM_VERIFIED',
            verifiedCandidateIndex: mappedIdx,
            reason: fullRes.pageSummary !== '' ? fullRes.pageSummary : fullRes.reason
          };
        } else {
          const rawReason = fullRes.reason !== '' ? fullRes.reason : 'empty_vlm_elements';
          const fallbackDetail = VisualGrounding.stripErrorPrefix(rawReason);
          hilog.warn(0x0000, 'yunkai', 'pf vlm full-screen fallback reason=%{public}s', fallbackDetail);
          return {
            status: 'OK',
            snapshot: mergedSnap,
            privacyState: input.gate.getState(),
            tierUsed: tier,
            verifiedCandidateIndex: -1,
            reason: `vlm_fallback:${fallbackDetail}`
          };
        }
      }
    }

    return {
      status: 'OK',
      snapshot: mergedSnap,
      privacyState: input.gate.getState(),
      tierUsed: tier,
      verifiedCandidateIndex: -1,
      reason: tr.reason
    };
  }
}
