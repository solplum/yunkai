import nativePrivacy, {
  NativePrivacyCapabilities,
  NativePrivacyEvent,
  NativeStartResult,
  NativeStopResult
} from 'libyunkai_screen_privacy.so';
import { PrivacyGateTransition, PrivacyScreenGate, ScreenPrivacyEvent } from './PrivacyScreenGate';

export type CaptureLifecycleState = 'IDLE' | 'STARTING' | 'ACTIVE' | 'PAUSED' | 'STOPPED';

export class AvScreenCaptureService {
  readonly gate: PrivacyScreenGate = new PrivacyScreenGate();
  private lifecycleState: CaptureLifecycleState = 'IDLE';
  private activeSessionId: number = 0;
  private lastNativeGen: number = 0;
  private onTakeoverCb: ((tr: PrivacyGateTransition) => void) | null = null;

  getCapabilities(): NativePrivacyCapabilities {
    try {
      return nativePrivacy.getCapabilities();
    } catch (_e) {
      return {
        nativePrivacyApiLevel: 0,
        supportsPrivacyProtectCallback: false,
        supportsPrivacyMaskStrategy: false,
        supportsContentChangedCallback: false
      };
    }
  }

  getLifecycleState(): CaptureLifecycleState {
    return this.lifecycleState;
  }

  isRunning(): boolean {
    return this.lifecycleState === 'ACTIVE';
  }

  getNativeAuthGeneration(): number {
    try {
      return nativePrivacy.getAuthGeneration();
    } catch (_e) {
      return 0;
    }
  }

  canDispatchEgress(expectedGateGen?: number): boolean {
    if (!this.gate.canSendFrameToVlm(expectedGateGen)) {
      return false;
    }
    if (this.activeSessionId > 0) {
      const nativeNow = this.getNativeAuthGeneration();
      if (nativeNow <= 0 || nativeNow !== this.lastNativeGen) {
        return false;
      }
    }
    return true;
  }

  start(
    width: number = 720,
    height: number = 1280,
    privacyMaskMode: number = 0,
    onTakeover?: (tr: PrivacyGateTransition) => void
  ): NativeStartResult {
    this.onTakeoverCb = onTakeover !== undefined ? onTakeover : null;
    this.gate.reset('session_starting');
    this.lifecycleState = 'STARTING';
    this.activeSessionId = 0;
    this.lastNativeGen = 0;
    try {
      const res: NativeStartResult = nativePrivacy.startSession(
        width,
        height,
        privacyMaskMode,
        (ev: NativePrivacyEvent): void => {
          this.handleNativeEvent(ev);
        }
      );
      if (res.ok) {
        this.activeSessionId = res.sessionId;
        this.lastNativeGen = res.generation;
      } else {
        this.lifecycleState = 'STOPPED';
        this.gate.reset(`start_failed:${res.detail}`);
      }
      return res;
    } catch (e) {
      this.lifecycleState = 'STOPPED';
      this.gate.reset('native_bridge_error');
      return {
        ok: false,
        errCode: -1,
        sessionId: 0,
        generation: 0,
        detail: (e as Error).message
      };
    }
  }

  stop(): NativeStopResult {
    const sid = this.activeSessionId;
    this.activeSessionId = 0;
    this.lastNativeGen = 0;
    this.lifecycleState = 'STOPPED';
    this.gate.reset('session_stopped');
    try {
      return nativePrivacy.stopSession(sid > 0 ? sid : undefined);
    } catch (_e) {
      return { ok: false, errCode: -1 };
    }
  }

  private handleNativeEvent(ev: NativePrivacyEvent): void {
    if (this.activeSessionId > 0 && ev.sessionId !== this.activeSessionId) {
      return;
    }
    this.lastNativeGen = ev.generation;
    const mapped: ScreenPrivacyEvent = {
      sessionId: ev.sessionId,
      generation: ev.generation,
      type: ev.type,
      code: ev.code,
      systemWindowProtection: ev.systemWindowProtection,
      sensitiveAppProtection: ev.sensitiveAppProtection,
      payloadValid: ev.payloadValid,
      timestamp: ev.timestamp
    };

    if (mapped.type === 'STARTED') {
      this.lifecycleState = 'ACTIVE';
    } else if (mapped.type === 'PAUSED') {
      this.lifecycleState = 'PAUSED';
    } else if (mapped.type === 'RESUMED') {
      this.lifecycleState = 'ACTIVE';
    }

    const tr = this.gate.onNativeEvent(mapped);
    if (mapped.type === 'STOPPED' || mapped.type === 'CANCELED' ||
      mapped.type === 'ERROR' || mapped.type === 'CONTENT_UNAVAILABLE') {
      const sid = this.activeSessionId;
      this.activeSessionId = 0;
      this.lifecycleState = 'STOPPED';
      if (sid > 0) {
        try {
          nativePrivacy.stopSession(sid);
        } catch (_e) {
          // Best-effort native cleanup.
        }
      }
    }
    if (tr.requiresHumanTakeover && this.onTakeoverCb !== null) {
      this.onTakeoverCb(tr);
    }
  }
}
