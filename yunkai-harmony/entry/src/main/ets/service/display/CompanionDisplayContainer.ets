import { HdcTransport } from '../hdc/HdcTransport';
import { DisplayContainer } from '../protocol/Protocols';
import { PrivacyGateTransition, PrivacyScreenGate, PrivacyTakeoverListener } from '../screen/PrivacyScreenGate';
import { ScreenNotify } from '../screen/ScreenNotify';

export class CompanionDisplayContainer implements DisplayContainer {
  readonly kind: 'COMPANION' = 'COMPANION';
  private activeDisplayId: number = -1;
  private lastReason: string = 'not_prepared';
  private lifecycleGen: number = 0;
  private lastTakeoverGateGen: number = -1;
  private takeoverListener: PrivacyTakeoverListener | null = null;
  private readonly transport: HdcTransport;
  private readonly gate: PrivacyScreenGate;
  private readonly targetDisplayId: number;

  constructor(
    transport: HdcTransport,
    gate: PrivacyScreenGate,
    targetDisplayId: number = 0
  ) {
    this.transport = transport;
    this.gate = gate;
    this.targetDisplayId = Number.isInteger(targetDisplayId) && targetDisplayId >= 0 ? targetDisplayId : -1;
  }

  get displayId(): number {
    return this.activeDisplayId;
  }

  getLastReason(): string {
    return this.lastReason;
  }

  private detachGateListener(): void {
    if (this.takeoverListener !== null) {
      this.gate.removeTakeoverListener(this.takeoverListener);
      this.takeoverListener = null;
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

    if (this.targetDisplayId < 0) {
      this.activeDisplayId = -1;
      this.lastReason = 'invalid_target_display_id';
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

    let online = false;
    try {
      online = await this.transport.probe();
    } catch (e) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = `companion_probe_error:${(e as Error).message}`;
      return false;
    }

    if (this.lifecycleGen !== startGen || !(await this.enforcePrivacyGuard())) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      return false;
    }
    if (!online) {
      this.detachGateListener();
      this.activeDisplayId = -1;
      this.lastReason = 'companion_transport_unreachable';
      return false;
    }

    this.activeDisplayId = this.targetDisplayId;
    this.lastReason = 'companion_display_ready';
    return true;
  }

  async release(): Promise<void> {
    this.lifecycleGen++;
    this.activeDisplayId = -1;
    this.lastReason = 'released';
    this.detachGateListener();
  }
}
