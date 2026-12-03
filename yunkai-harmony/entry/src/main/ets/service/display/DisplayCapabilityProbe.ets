import { DisplayCapability } from '../protocol/Protocols';
import { HdcTransport } from '../hdc/HdcTransport';

export interface DisplayProbeReport {
  capability: DisplayCapability;
  displayIds: number[];
  rawParam: string;
}

interface ParsedDisplayCapabilities {
  probeOk?: boolean;
  wmMultiScreenEnable?: boolean;
  canCreateVirtualScreen?: boolean;
  rawParam?: string;
  displayIds?: number[];
}

export class DisplayCapabilityProbe {
  static async probe(
    primaryTransport: HdcTransport | null,
    companionTransport: HdcTransport | null = null
  ): Promise<DisplayProbeReport> {
    let wmMulti = false;
    let canVirtual = false;
    let rawParam = '';
    const displayIds: number[] = [];
    const details: string[] = [];

    if (primaryTransport === null) {
      details.push('primary_transport_unconfigured');
    } else {
      try {
        const resp = await primaryTransport.execAction({ action: 'probeCapabilities', displayId: 0 });
        if (!resp.ok || resp.capabilitiesJson === undefined || resp.capabilitiesJson.trim() === '') {
          details.push(`primary_probe_failed:${resp.detail}`);
        } else {
          const parsed = JSON.parse(resp.capabilitiesJson) as ParsedDisplayCapabilities;
          const probeOk = parsed.probeOk === true;
          if (!probeOk) {
            details.push('capabilities_probe_reported_false');
          } else {
            wmMulti = parsed.wmMultiScreenEnable === true;
            canVirtual = wmMulti && parsed.canCreateVirtualScreen === true;
            rawParam = typeof parsed.rawParam === 'string' ? parsed.rawParam : '';
            if (Array.isArray(parsed.displayIds)) {
              for (let i = 0; i < parsed.displayIds.length; i++) {
                const id = parsed.displayIds[i];
                if (typeof id === 'number' && Number.isInteger(id) && id >= 0 && !displayIds.includes(id)) {
                  displayIds.push(id);
                }
              }
            }
            details.push(`wm_multi=${wmMulti}`);
          }
        }
      } catch (e) {
        wmMulti = false;
        canVirtual = false;
        rawParam = '';
        displayIds.length = 0;
        details.push(`primary_probe_error:${(e as Error).message}`);
      }
    }

    let companionAvailable = false;
    if (companionTransport !== null) {
      try {
        companionAvailable = await companionTransport.probe();
        details.push(`companion=${companionAvailable}`);
      } catch (_e) {
        companionAvailable = false;
        details.push('companion_probe_error');
      }
    }

    return {
      capability: {
        wmMultiScreenEnable: wmMulti,
        canCreateVirtualScreen: canVirtual,
        companionAvailable: companionAvailable,
        detail: details.join('; ')
      },
      displayIds: displayIds,
      rawParam: rawParam
    };
  }
}
