import { HdcActionResponse, HdcTransport } from '../hdc/HdcTransport';
import { DisplayContainer } from '../protocol/Protocols';
import { PrivacyGateTransition, PrivacyScreenGate, PrivacyTakeoverListener } from '../screen/PrivacyScreenGate';
import { ScreenNotify } from '../screen/ScreenNotify';
import { DisplayCapabilityProbe } from './DisplayCapabilityProbe';

export class VirtualDisplayContainer implements DisplayContainer {
  readonly kind: 'VIRTUAL' = 'VIRTUAL';
  private activeDisplayId: number = -1;
  private lastReason: string = 'not_prepared';
  private lifecycleGen: number = 0;
  private lastTakeoverGateGen: number = -1;
  private takeoverListener: PrivacyTakeoverListener | null = null;
  private readonly transport: HdcTransport;
  private readonly gate: PrivacyScreenGate;
  private readonly targetBundle: string;
  private readonly foregroundBundle: string;

  constructor(
    transport: HdcTransport,
    gate: PrivacyScreenGate,
    targetBundle: string,
    foregroundBundle: string = ''
  ) {
    this.transport = transport;
    this.gate = gate;
    this.targetBundle = targetBundle.trim();
    this.foregroundBundle = foregroundBundle.trim();
  }

  get displayId(): number {
    return this.activeDisplayId;
  }

  getLastReason(): string {
    return this.lastReason;
  }

  static isMainScreenBusy(targetBundle: string, foregroundBundle: string): boolean {
    const target = targetBundle.trim();
    const fg = foregroundBundle.trim();
    return target === '' || fg === '' || target === fg;
  }

  private detachGateListener(): void {
    if (this.takeoverListener !== null) {
      this.gate.removeTakeoverListener(this.takeoverListener);
      this.takeoverListener = null;
    }
  }

  private async releaseDisplayBestEffort(displayId: number): Promise<void> {
    if (!Number.isInteger(displayId) || displayId <= 0) {
      return;
    }
    try {
      await this.transport.execAction({ action: 'releaseVirtualDisplay', displayId: displayId });
    } catch (_e) {
      // Best-effort cleanup when display server or relay is already torn down.
    }
  }

  private async notifyTakeoverOnce(reason: string, gateGen: number): Promise<void> {
    if (this.lastTakeoverGateGen === gateGen) {
      return;
    }
    this.lastTakeoverGateGen = gateGen;
    await ScreenNotify.notifyTakeover(reason);
  }

  private async handleTakeoverEvent(reason: string, gateGen: number): Promise<void> {
    await this.release();
    this.lastReason = `privacy_takeover:${reason}`;
    await this.notifyTakeoverOnce(reason, gateGen);
  }

  async enforcePrivacyGuard(): Promise<boolean> {
    if (this.gate.isHardwarePrivacyActive() || this.gate.getState() === 'KNOWN_SENSITIVE') {
      const reason = this.gate.getLastReason();
      const gateGen = this.gate.getGeneration();
      await this.release();
      this.lastReason = `privacy_takeover:${reason}`;
      await this.notifyTakeoverOnce(reason, gateGen);
      return false;
    }
    return true;
  }

  async prepare(): Promise<boolean> {
    const startGen = ++this.lifecycleGen;
    this.detachGateListener();

    if (VirtualDisplayContainer.isMainScreenBusy(this.targetBundle, this.foregroundBundle)) {
      this.activeDisplayId = -1;
      if (this.targetBundle === '') {
        this.lastReason = 'IN_USE_ON_MAIN:empty_target_bundle';
      } else if (this.foregroundBundle === '') {
        this.lastReason = 'IN_USE_ON_MAIN:unknown_foreground_bundle';
      } else {
        this.lastReason = `IN_USE_ON_MAIN:${this.targetBundle}`;
      }
      return false;
    }

    if (!(await this.enforcePrivacyGuard()) || this.lifecycleGen !== startGen) {
      this.activeDisplayId = -1;
      return false;
    }

    const listener: PrivacyTakeoverListener = (transition: PrivacyGateTransition): void => {
      if (transition.requiresHumanTakeover) {
        void this.handleTakeoverEvent(transition.reason, transition.generation);
      }
    };
    this.takeoverListener = listener;
    this.gate.addTakeoverListener(listener);

    const preProbe = await DisplayCapabilityProbe.probe(this.transport, null);
    if (this.lifecycleGen !== startGen || !(await this.enforcePrivacyGuard())) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      return false;
    }
    if (!preProbe.capability.wmMultiScreenEnable || !preProbe.capability.canCreateVirtualScreen) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = `wm_multi_screen_disabled:${preProbe.capability.detail}`;
      return false;
    }

    const extra: Record<string, string> = {};
    extra['targetBundle'] = this.targetBundle;
    extra['foregroundBundle'] = this.foregroundBundle;
    let resp: HdcActionResponse;
    try {
      resp = await this.transport.execAction({
        action: 'virtualDisplay',
        displayId: 0,
        extra: extra
      });
    } catch (e) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = `virtual_screen_create_error:${(e as Error).message}`;
      return false;
    }

    if (!resp.ok || !Number.isInteger(resp.displayId) || resp.displayId <= 0) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = `virtual_screen_create_denied:${resp.detail}`;
      return false;
    }

    if (preProbe.displayIds.includes(resp.displayId)) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = `virtual_display_preexisting_collision:${resp.displayId}`;
      return false;
    }

    if (this.lifecycleGen !== startGen || !(await this.enforcePrivacyGuard())) {
      await this.releaseDisplayBestEffort(resp.displayId);
      this.detachGateListener();
      this.activeDisplayId = -1;
      return false;
    }

    const postProbe = await DisplayCapabilityProbe.probe(this.transport, null);
    if (this.lifecycleGen !== startGen || !(await this.enforcePrivacyGuard())) {
      await this.releaseDisplayBestEffort(resp.displayId);
      this.detachGateListener();
      this.activeDisplayId = -1;
      return false;
    }
    if (
      !postProbe.capability.wmMultiScreenEnable ||
      !postProbe.capability.canCreateVirtualScreen ||
      !postProbe.displayIds.includes(resp.displayId)
    ) {
      await this.releaseDisplayBestEffort(resp.displayId);
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = `virtual_display_unverified:${resp.displayId}`;
      return false;
    }

    this.activeDisplayId = resp.displayId;
    this.lastReason = 'virtual_display_ready';
    return true;
  }

  async release(): Promise<void> {
    this.lifecycleGen++;
    const heldId = this.activeDisplayId;
    this.activeDisplayId = -1;
    this.lastReason = 'released';
    this.detachGateListener();
    await this.releaseDisplayBestEffort(heldId);
  }
}
