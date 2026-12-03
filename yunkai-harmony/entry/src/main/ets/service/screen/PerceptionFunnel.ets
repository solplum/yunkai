import { LlmClient } from '../LlmClient';
import { ScreenDriver, ScreenDriverNode, ScreenDriverSnapshot } from '../protocol/Protocols';
import { AvScreenCaptureService } from './AvScreenCaptureService';
import { FrameLumaGrid } from './FrameLumaGrid';
import { OcrSpatialMerger, OcrSpan } from './OcrSpatialMerger';
import { OfflineOcrEngine } from './OfflineOcrEngine';
import { PrivacyGateState, PrivacyScreenGate } from './PrivacyScreenGate';
import { ScreenFormat } from './ScreenLogic';
import { VisualGrounding } from './VisualGrounding';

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
      return {
        status: 'HUMAN_TAKEOVER_REQUIRED',
        snapshot: emptyRedactedSnapshot(input.displayId, ''),
        privacyState: input.gate.getState(),
        tierUsed: 'TREE',
        verifiedCandidateIndex: -1,
        reason: input.gate.getLastReason()
      };
    }

    let snap: ScreenDriverSnapshot = emptyRedactedSnapshot(input.displayId, '');
    const connected = input.driver !== null ? await input.driver.isConnected() : false;
    if (connected && input.driver !== null) {
      snap = await input.driver.dumpLayout(input.displayId);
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

    if (rgba === null && connected && input.driver !== null) {
      const encoded = await input.driver.screenCap(input.displayId);
      if (encoded.length > 0) {
        // decodeAndRecognize computes luma BEFORE OCR and skips OCR automatically if mostly black.
        const res = await OfflineOcrEngine.decodeAndRecognize(encoded, true);
        rgba = res.rgba;
        width = res.width;
        height = res.height;
        luma = res.lumaGrid;
        if (res.isMostlyBlack) {
          return {
            status: 'HUMAN_TAKEOVER_REQUIRED',
            snapshot: emptyRedactedSnapshot(input.displayId, snap.bundleName),
            privacyState: input.gate.getState(),
            tierUsed: 'TREE',
            verifiedCandidateIndex: -1,
            reason: 'black_frame_requires_human_takeover'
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
          status: 'HUMAN_TAKEOVER_REQUIRED',
          snapshot: emptyRedactedSnapshot(input.displayId, snap.bundleName),
          privacyState: input.gate.getState(),
          tierUsed: 'TREE',
          verifiedCandidateIndex: -1,
          reason: 'black_frame_requires_human_takeover'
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

    if (query !== '' && readable < ScreenFormat.MIN_TEXT_NODES && rgba !== null &&
      (llm !== null || input.fakeVlmPick !== undefined) && input.gate.canSendFrameToVlm(startGen)) {
      const candidateIndices: number[] = [];
      const candidates: ScreenDriverNode[] = [];
      for (let i = 0; i < mergedNodes.length; i++) {
        const n = mergedNodes[i];
        if (n.clickable || n.cls === 'ocr:text') {
          candidateIndices.push(i);
          candidates.push(n);
        }
      }
      const vlmRes = await VisualGrounding.verifyCandidateWithVlm(
        input.gate,
        rgba,
        width,
        height,
        candidates,
        query,
        llm,
        input.fakeVlmPick,
        input.captureService
      );
      if (vlmRes.blocked) {
        return {
          status: 'HUMAN_TAKEOVER_REQUIRED',
          snapshot: emptyRedactedSnapshot(input.displayId, snap.bundleName),
          privacyState: input.gate.getState(),
          tierUsed: tier,
          verifiedCandidateIndex: -1,
          reason: vlmRes.reason
        };
      }
      if (vlmRes.ok && vlmRes.verifiedCandidateIndex >= 0 && vlmRes.verifiedCandidateIndex < candidateIndices.length) {
        return {
          status: 'OK',
          snapshot: mergedSnap,
          privacyState: input.gate.getState(),
          tierUsed: 'VLM_VERIFIED',
          // Map candidate index back to mergedSnap.nodes index so callers never mismatch.
          verifiedCandidateIndex: candidateIndices[vlmRes.verifiedCandidateIndex],
          reason: vlmRes.reason
        };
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
