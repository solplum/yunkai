import { HdcTransport } from '../hdc/HdcTransport';
import { DisplayCapability, DisplayContainer } from '../protocol/Protocols';
import { PrivacyScreenGate } from '../screen/PrivacyScreenGate';
import { CompanionDisplayContainer } from './CompanionDisplayContainer';
import { DisplayCapabilityProbe } from './DisplayCapabilityProbe';
import { VirtualDisplayContainer } from './VirtualDisplayContainer';

export class UnavailableDisplayContainer implements DisplayContainer {
  readonly kind: 'UNAVAILABLE' = 'UNAVAILABLE';
  readonly displayId: number = -1;
  private readonly reason: string;

  constructor(reason: string) {
    this.reason = reason;
  }

  getLastReason(): string {
    return this.reason;
  }

  async prepare(): Promise<boolean> {
    return false;
  }

  async release(): Promise<void> {
    // No external display resource held.
  }
}

export interface DisplaySelectionResult {
  container: DisplayContainer;
  capability: DisplayCapability;
  downgradedFromVirtual: boolean;
  reason: string;
}

export class DisplayContainerRouter {
  private static isSameTransport(primary: HdcTransport | null, companion: HdcTransport | null): boolean {
    if (primary === null || companion === null) {
      return false;
    }
    if (primary === companion) {
      return true;
    }
    const pKey = primary.endpointKey !== undefined ? primary.endpointKey.trim().toLowerCase() : '';
    const cKey = companion.endpointKey !== undefined ? companion.endpointKey.trim().toLowerCase() : '';
    return pKey !== '' && cKey !== '' && pKey === cKey;
  }

  static async selectAndPrepare(
    primaryTransport: HdcTransport | null,
    companionTransport: HdcTransport | null,
    gate: PrivacyScreenGate,
    targetBundle: string,
    foregroundBundle: string = ''
  ): Promise<DisplaySelectionResult> {
    const sameCompanion = DisplayContainerRouter.isSameTransport(primaryTransport, companionTransport);
    const effectiveCompanion: HdcTransport | null = sameCompanion ? null : companionTransport;
    const probe = await DisplayCapabilityProbe.probe(primaryTransport, effectiveCompanion);
    const cap = probe.capability;
    if (sameCompanion) {
      cap.detail = cap.detail !== '' ? `${cap.detail}; companion_same_transport_rejected` : 'companion_same_transport_rejected';
    }
    let virtualFailureReason = '';

    if (primaryTransport !== null && cap.wmMultiScreenEnable && cap.canCreateVirtualScreen) {
      const virtualContainer = new VirtualDisplayContainer(
        primaryTransport,
        gate,
        targetBundle,
        foregroundBundle
      );
      let prepared = false;
      try {
        prepared = await virtualContainer.prepare();
      } catch (e) {
        prepared = false;
        virtualFailureReason = `virtual_prepare_error:${(e as Error).message}`;
      }
      if (prepared) {
        return {
          container: virtualContainer,
          capability: cap,
          downgradedFromVirtual: false,
          reason: 'virtual_display_prepared'
        };
      }
      if (virtualFailureReason === '') {
        virtualFailureReason = virtualContainer.getLastReason();
      }
      if (virtualFailureReason.startsWith('privacy_takeover:')) {
        return {
          container: new UnavailableDisplayContainer(virtualFailureReason),
          capability: cap,
          downgradedFromVirtual: false,
          reason: virtualFailureReason
        };
      }
    } else {
      virtualFailureReason = cap.detail !== '' ? cap.detail : 'virtual_display_unsupported';
    }

    if (effectiveCompanion !== null && cap.companionAvailable) {
      const companion = new CompanionDisplayContainer(effectiveCompanion, gate, 0);
      let compPrepared = false;
      let compErrReason = '';
      try {
        compPrepared = await companion.prepare();
      } catch (e) {
        compPrepared = false;
        compErrReason = `companion_prepare_error:${(e as Error).message}`;
      }
      if (compPrepared) {
        return {
          container: companion,
          capability: cap,
          downgradedFromVirtual: true,
          reason: `downgraded_to_companion:${virtualFailureReason}`
        };
      }
      const compReason = compErrReason !== '' ? compErrReason : companion.getLastReason();
      const combined = `${virtualFailureReason}; ${compReason}`;
      return {
        container: new UnavailableDisplayContainer(combined),
        capability: cap,
        downgradedFromVirtual: true,
        reason: combined
      };
    }

    const finalReason = sameCompanion
      ? `${virtualFailureReason}; companion_same_transport_rejected`
      : virtualFailureReason;
    return {
      container: new UnavailableDisplayContainer(finalReason),
      capability: cap,
      downgradedFromVirtual: false,
      reason: finalReason
    };
  }
}
