import { PrivacyGate } from '../../memory/PrivacyGate';
import { ScreenBlacklist, ScreenGuard } from './ScreenLogic';
import { FrameLumaGrid } from './FrameLumaGrid';

export type PrivacyGateState = 'VERIFIED_PLAIN' | 'KNOWN_SENSITIVE' | 'UNKNOWN';

export interface ScreenPrivacyEvent {
  sessionId?: number;
  generation?: number;
  type: string;
  code: number;
  systemWindowProtection: boolean;
  sensitiveAppProtection: boolean;
  payloadValid?: boolean;
  timestamp: number;
}

export interface PrivacyGateTransition {
  state: PrivacyGateState;
  requiresHumanTakeover: boolean;
  reason: string;
  generation: number;
  updatedAt: number;
}

export type PrivacyTakeoverListener = (transition: PrivacyGateTransition) => void;

export class PrivacyScreenGate {
  private state: PrivacyGateState = 'UNKNOWN';
  private privateSceneActive: boolean = false;
  private contentHidden: boolean = false;
  private protectPayloadUnknown: boolean = false;
  private systemWindowMaskEnabled: boolean = false;
  private sensitiveAppMaskEnabled: boolean = false;
  private paused: boolean = false;
  private generation: number = 1;
  private lastReason: string = 'init_fail_closed';
  private lastUpdatedAt: number = 0;
  private readonly takeoverListeners: Set<PrivacyTakeoverListener> = new Set<PrivacyTakeoverListener>();

  addTakeoverListener(listener: PrivacyTakeoverListener): void {
    this.takeoverListeners.add(listener);
  }

  removeTakeoverListener(listener: PrivacyTakeoverListener): void {
    this.takeoverListeners.delete(listener);
  }

  getState(): PrivacyGateState {
    return this.state;
  }

  getGeneration(): number {
    return this.generation;
  }

  getLastReason(): string {
    return this.lastReason;
  }

  isHardwarePrivacyActive(): boolean {
    return this.privateSceneActive || this.contentHidden || this.protectPayloadUnknown;
  }

  hasSystemMaskingConfigured(): boolean {
    return this.systemWindowMaskEnabled || this.sensitiveAppMaskEnabled;
  }

  canSendFrameToVlm(expectedGeneration?: number): boolean {
    if (this.state !== 'VERIFIED_PLAIN' || this.isHardwarePrivacyActive() || this.paused) {
      return false;
    }
    if (expectedGeneration !== undefined && expectedGeneration !== this.generation) {
      return false;
    }
    return true;
  }

  reset(reason: string = 'gate_reset'): PrivacyGateTransition {
    this.generation++;
    this.state = 'UNKNOWN';
    this.privateSceneActive = false;
    this.contentHidden = false;
    this.protectPayloadUnknown = false;
    this.systemWindowMaskEnabled = false;
    this.sensitiveAppMaskEnabled = false;
    this.paused = false;
    this.lastReason = reason;
    this.lastUpdatedAt = Date.now();
    return this.snapshot(false);
  }

  markBlocked(reason: string): PrivacyGateTransition {
    this.generation++;
    this.state = 'KNOWN_SENSITIVE';
    this.lastReason = reason;
    this.lastUpdatedAt = Date.now();
    return this.snapshot(true);
  }

  onNativeEvent(ev: ScreenPrivacyEvent): PrivacyGateTransition {
    const now = ev.timestamp > 0 ? ev.timestamp : Date.now();
    this.lastUpdatedAt = now;

    if (ev.type === 'ENTER_PRIVATE_SCENE') {
      this.generation++;
      this.privateSceneActive = true;
      this.state = 'KNOWN_SENSITIVE';
      this.lastReason = ev.type;
      return this.snapshot(true);
    }

    if (ev.type === 'CONTENT_HIDE') {
      this.generation++;
      this.contentHidden = true;
      this.state = 'KNOWN_SENSITIVE';
      this.lastReason = ev.type;
      return this.snapshot(true);
    }

    if (ev.type === 'EXIT_PRIVATE_SCENE') {
      this.generation++;
      this.privateSceneActive = false;
      this.state = this.contentHidden ? 'KNOWN_SENSITIVE' : 'UNKNOWN';
      this.lastReason = this.contentHidden ? 'CONTENT_HIDE_STILL_ACTIVE' : 'EXIT_PRIVATE_SCENE_AWAITING_FRAME_VERIFY';
      return this.snapshot(this.contentHidden);
    }

    if (ev.type === 'CONTENT_VISIBLE') {
      this.generation++;
      this.contentHidden = false;
      this.state = this.privateSceneActive ? 'KNOWN_SENSITIVE' : 'UNKNOWN';
      this.lastReason = this.privateSceneActive ? 'PRIVATE_SCENE_STILL_ACTIVE' : 'CONTENT_VISIBLE_AWAITING_FRAME_VERIFY';
      return this.snapshot(this.privateSceneActive);
    }

    if (ev.type === 'PRIVACY_PROTECT') {
      this.generation++;
      if (ev.payloadValid === false) {
        this.protectPayloadUnknown = true;
        this.state = this.isSceneHardLocked() ? 'KNOWN_SENSITIVE' : 'UNKNOWN';
        this.lastReason = 'PRIVACY_PROTECT_MISSING_PAYLOAD';
        return this.snapshot(this.isSceneHardLocked());
      }
      this.protectPayloadUnknown = false;
      this.systemWindowMaskEnabled = ev.systemWindowProtection;
      this.sensitiveAppMaskEnabled = ev.sensitiveAppProtection;
      // Protection switch changes drop VERIFIED_PLAIN back to UNKNOWN without overriding active private/hidden scenes.
      if (this.privateSceneActive || this.contentHidden) {
        this.state = 'KNOWN_SENSITIVE';
        this.lastReason = this.privateSceneActive ? 'PRIVATE_SCENE_STILL_ACTIVE' : 'CONTENT_HIDE_STILL_ACTIVE';
        return this.snapshot(true);
      }
      this.state = 'UNKNOWN';
      this.lastReason = (ev.systemWindowProtection || ev.sensitiveAppProtection)
        ? 'PRIVACY_PROTECT_UPDATED_REVERIFY'
        : 'PRIVACY_PROTECT_CLEARED_UNVERIFIED';
      return this.snapshot(false);
    }

    if (ev.type === 'PAUSED') {
      this.generation++;
      this.paused = true;
      if (!this.isSceneHardLocked()) {
        this.state = 'UNKNOWN';
      }
      this.lastReason = 'CAPTURE_PAUSED';
      return this.snapshot(this.isSceneHardLocked());
    }

    if (ev.type === 'RESUMED') {
      this.generation++;
      this.paused = false;
      if (!this.isSceneHardLocked()) {
        this.state = 'UNKNOWN';
      }
      this.lastReason = 'CAPTURE_RESUMED_AWAITING_VERIFY';
      return this.snapshot(this.isSceneHardLocked());
    }

    if (ev.type === 'STARTED') {
      this.generation++;
      this.paused = false;
      if (!this.isSceneHardLocked()) {
        this.state = 'UNKNOWN';
      }
      this.lastReason = 'CAPTURE_STARTED_AWAITING_VERIFY';
      return this.snapshot(this.isSceneHardLocked());
    }

    if (ev.type === 'CANCELED' || ev.type === 'STOPPED' || ev.type === 'ERROR' || ev.type === 'CONTENT_UNAVAILABLE') {
      this.generation++;
      this.privateSceneActive = false;
      this.contentHidden = false;
      this.protectPayloadUnknown = false;
      this.paused = false;
      this.state = 'UNKNOWN';
      this.lastReason = ev.type;
      return this.snapshot(false);
    }

    return this.snapshot(this.state === 'KNOWN_SENSITIVE');
  }

  verifyFrameAndContent(
    bundleName: string,
    extractedText: string,
    lumaGrid: number[],
    userBlacklist?: Set<string>,
    expectedGeneration?: number,
    contentChecked: boolean = true
  ): PrivacyGateTransition {
    this.lastUpdatedAt = Date.now();
    const effectiveBlacklist = userBlacklist !== undefined ? userBlacklist : new Set<string>();

    if (ScreenBlacklist.isBlocked(bundleName, effectiveBlacklist)) {
      this.generation++;
      this.state = 'KNOWN_SENSITIVE';
      this.lastReason = `bundle_blacklisted:${bundleName}`;
      return this.snapshot(true);
    }

    if (ScreenGuard.hasSensitive(extractedText) || PrivacyGate.check(extractedText, 'strict') !== null) {
      this.generation++;
      this.state = 'KNOWN_SENSITIVE';
      this.lastReason = 'sensitive_text_detected';
      return this.snapshot(true);
    }

    if (this.isSceneHardLocked()) {
      this.state = 'KNOWN_SENSITIVE';
      this.lastReason = this.privateSceneActive ? 'ENTER_PRIVATE_SCENE' : 'CONTENT_HIDE';
      return this.snapshot(true);
    }

    if (this.paused || this.protectPayloadUnknown) {
      this.state = 'UNKNOWN';
      this.lastReason = this.paused ? 'CAPTURE_PAUSED' : 'PRIVACY_PROTECT_MISSING_PAYLOAD';
      return this.snapshot(false);
    }

    if (expectedGeneration !== undefined && expectedGeneration !== this.generation) {
      this.state = 'UNKNOWN';
      this.lastReason = `stale_frame_generation:${expectedGeneration}!=${this.generation}`;
      return this.snapshot(false);
    }

    if (FrameLumaGrid.isMostlyBlack(lumaGrid)) {
      this.state = 'UNKNOWN';
      this.lastReason = 'black_or_empty_frame_blocked';
      return this.snapshot(false);
    }

    if (!contentChecked) {
      this.state = 'UNKNOWN';
      this.lastReason = 'frame_content_unverified';
      return this.snapshot(false);
    }

    this.state = 'VERIFIED_PLAIN';
    this.lastReason = 'verified_plain';
    return this.snapshot(false);
  }

  private isSceneHardLocked(): boolean {
    return this.privateSceneActive || this.contentHidden;
  }

  private snapshot(requiresHumanTakeover: boolean): PrivacyGateTransition {
    const transition: PrivacyGateTransition = {
      state: this.state,
      requiresHumanTakeover: requiresHumanTakeover,
      reason: this.lastReason,
      generation: this.generation,
      updatedAt: this.lastUpdatedAt
    };
    if (requiresHumanTakeover && this.takeoverListeners.size > 0) {
      const listeners = Array.from(this.takeoverListeners);
      for (let i = 0; i < listeners.length; i++) {
        try {
          listeners[i](transition);
        } catch (_e) {
          // Keep gate transition resilient if an observer fails while releasing resources.
        }
      }
    }
    return transition;
  }
}
