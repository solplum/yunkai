import { TextInjectResult, TextInjector } from '../service/protocol/Protocols';
import { ImeBridge } from './ImeBridge';

export class ImeTextInjector implements TextInjector {
  private readonly bridge: ImeBridge;
  private readonly userInitiated: boolean;

  constructor(bridge: ImeBridge = ImeBridge.shared, userInitiated: boolean = false) {
    this.bridge = bridge;
    this.userInitiated = userInitiated;
  }

  isAvailable(): boolean {
    if (!this.bridge.hasClient()) {
      return false;
    }
    const g = this.bridge.guard;
    if (g.isCurrentEditorSensitive()) {
      return false;
    }
    if (!this.userInitiated && g.getEffectiveSecurityMode() !== 'FULL') {
      return false;
    }
    return true;
  }

  async injectText(text: string, expectedEpoch?: number): Promise<TextInjectResult> {
    const client = this.bridge.getClient();
    if (client === null || !this.bridge.hasClient()) {
      return { ok: false, method: 'BLOCKED', reason: 'ime_not_active_or_unbound' };
    }
    const perm = this.bridge.guard.canInject(expectedEpoch, this.userInitiated);
    if (!perm.allowed) {
      return { ok: false, method: 'BLOCKED', reason: perm.reason };
    }
    try {
      // Use InputClient.insertText directly so Chinese/Emoji/multiline input never touches clipboard.
      const ok = await client.insertText(text);
      if (!ok) {
        return { ok: false, method: 'BLOCKED', reason: 'insertText_returned_false' };
      }
      return { ok: true, method: 'IME_DIRECT', reason: 'inserted' };
    } catch (e) {
      return { ok: false, method: 'BLOCKED', reason: `insertText_error:${(e as Error).message}` };
    }
  }
}
