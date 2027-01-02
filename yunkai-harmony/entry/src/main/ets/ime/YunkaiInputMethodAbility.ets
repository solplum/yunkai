import { Want } from '@kit.AbilityKit';
import { display, font } from '@kit.ArkUI';
import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import { ConfigStore } from '../store/ConfigStore';
import { ImeBridge, ImeClientAdapter } from './ImeBridge';
import { IME_PATTERN_UNAVAILABLE, ImeSecurityMode } from './ImeSafetyGuard';

class LiveImeClientAdapter implements ImeClientAdapter {
  private readonly kbController: inputMethodEngine.KeyboardController;
  private readonly inputClient: inputMethodEngine.InputClient;

  constructor(
    kbController: inputMethodEngine.KeyboardController,
    inputClient: inputMethodEngine.InputClient
  ) {
    this.kbController = kbController;
    this.inputClient = inputClient;
  }

  async insertText(text: string): Promise<boolean> {
    return await this.inputClient.insertText(text);
  }

  async deleteForward(length: number): Promise<boolean> {
    return await this.inputClient.deleteForward(length);
  }

  async sendKeyFunction(action: number): Promise<boolean> {
    return await this.inputClient.sendKeyFunction(action);
  }

  async hideKeyboard(): Promise<void> {
    await this.kbController.hide();
  }
}

export default class YunkaiInputMethodAbility extends InputMethodExtensionAbility {
  private ability: inputMethodEngine.InputMethodAbility | null = null;
  private delegate: inputMethodEngine.KeyboardDelegate | null = null;
  private panel: inputMethodEngine.Panel | null = null;
  private destroyed: boolean = false;
  private modeReadSeq: number = 0;
  private appearanceReadSeq: number = 0;

  private readonly onInputStart = (
    kbController: inputMethodEngine.KeyboardController,
    inputClient: inputMethodEngine.InputClient
  ): void => {
    this.handleInputStart(kbController, inputClient);
  };

  private readonly onInputStop = (): void => {
    ImeBridge.shared.detachSession();
  };

  private readonly onKeyboardShow = (): void => {
    this.syncSecurityModesAsync();
    this.syncAppearanceAsync();
  };

  private readonly onKeyboardHide = (): void => {};

  private readonly onSecurityModeChange = (mode: inputMethodEngine.SecurityMode): void => {
    ImeBridge.shared.setSystemSecurityMode(this.mapSystemMode(mode));
  };

  private readonly onEditorAttrChanged = (attr: inputMethodEngine.EditorAttribute): void => {
    const bundle = attr.bundleName !== undefined ? attr.bundleName : '';
    ImeBridge.shared.onEditorAttributeChanged(attr.inputPattern, bundle);
  };

  private mapSystemMode(mode: inputMethodEngine.SecurityMode): ImeSecurityMode {
    return mode === inputMethodEngine.SecurityMode.FULL ? 'FULL' : 'BASIC';
  }

  private readSystemModeNow(): ImeSecurityMode {
    if (this.ability === null) {
      return 'BASIC';
    }
    try {
      return this.mapSystemMode(this.ability.getSecurityMode());
    } catch (_e) {
      return 'BASIC';
    }
  }

  private async syncSecurityModesAsync(): Promise<void> {
    const readSeq = ++this.modeReadSeq;
    ImeBridge.shared.setSystemSecurityMode(this.readSystemModeNow());
    try {
      const mode = await ConfigStore.getImeSecurityModeFresh(this.context);
      if (!this.destroyed && readSeq === this.modeReadSeq) {
        ImeBridge.shared.setSecurityMode(mode);
      }
    } catch (_e) {
      // Fail-closed if extension sandbox read fails.
      if (!this.destroyed && readSeq === this.modeReadSeq) {
        ImeBridge.shared.setSecurityMode('BASIC');
      }
    }
  }

  private async syncAppearanceAsync(): Promise<void> {
    const readSeq = ++this.appearanceReadSeq;
    try {
      const scheme = await ConfigStore.syncAppearanceForExtensionFresh(this.context);
      if (this.destroyed || readSeq !== this.appearanceReadSeq) {
        return;
      }
      AppStorage.setOrCreate('scheme', scheme);
    } catch (_e) {
      // Extension falls back to default architectural scheme on read error.
    }
  }

  onCreate(_want: Want): void {
    this.destroyed = false;
    try {
      font.registerFont({ familyName: 'Sora', familySrc: $rawfile('fonts/Sora.ttf') });
    } catch (_e) {
      // Font registration is optional in extension process.
    }
    ImeBridge.shared.guard.registerSensitivePatterns([
      inputMethodEngine.PATTERN_PASSWORD,
      inputMethodEngine.PATTERN_PASSWORD_SCREEN_LOCK,
      inputMethodEngine.PATTERN_PASSWORD_NUMBER,
      inputMethodEngine.PATTERN_NEW_PASSWORD,
      inputMethodEngine.PATTERN_ONE_TIME_CODE
    ]);

    this.ability = inputMethodEngine.getInputMethodAbility();
    this.delegate = inputMethodEngine.getKeyboardDelegate();

    this.syncSecurityModesAsync();
    this.syncAppearanceAsync();

    this.ability.on('inputStart', this.onInputStart);
    this.ability.on('inputStop', this.onInputStop);
    this.ability.on('keyboardShow', this.onKeyboardShow);
    this.ability.on('keyboardHide', this.onKeyboardHide);
    this.ability.on('securityModeChange', this.onSecurityModeChange);
    this.delegate.on('editorAttributeChanged', this.onEditorAttrChanged);

    this.initPanel();
  }

  private async handleInputStart(
    kbController: inputMethodEngine.KeyboardController,
    inputClient: inputMethodEngine.InputClient
  ): Promise<void> {
    // Synchronously invalidate previous binding BEFORE awaiting IPC/Preferences.
    const seq = ImeBridge.shared.beginBindingSequence();
    await this.syncSecurityModesAsync();
    this.syncAppearanceAsync();
    if (this.destroyed || seq !== ImeBridge.shared.getBindingSeq()) {
      return;
    }

    let pattern = IME_PATTERN_UNAVAILABLE;
    let bundle = '';
    try {
      const attr: inputMethodEngine.EditorAttribute = await inputClient.getEditorAttribute();
      pattern = attr.inputPattern;
      bundle = attr.bundleName !== undefined ? attr.bundleName : '';
    } catch (_e) {
      // Unavailable metadata fails closed as sensitive rather than defaulting to plain text.
      pattern = IME_PATTERN_UNAVAILABLE;
    }

    if (this.destroyed || seq !== ImeBridge.shared.getBindingSeq()) {
      return;
    }
    const adapter = new LiveImeClientAdapter(kbController, inputClient);
    ImeBridge.shared.commitBindingSequence(seq, adapter, pattern, bundle);
  }

  private async initPanel(): Promise<void> {
    if (this.ability === null || this.destroyed) {
      return;
    }
    let created: inputMethodEngine.Panel | null = null;
    try {
      const info: inputMethodEngine.PanelInfo = {
        type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
        flag: inputMethodEngine.PanelFlag.FLG_FIXED
      };
      created = await this.ability.createPanel(this.context, info);
      if (this.destroyed) {
        await this.ability.destroyPanel(created);
        return;
      }
      const d = display.getDefaultDisplaySync();
      const panelHeight = Math.max(220, Math.min(480, Math.round(d.height * 0.30)));
      await created.resize(d.width, panelHeight);
      if (this.destroyed) {
        await this.ability.destroyPanel(created);
        return;
      }
      await created.setUiContent('pages/YunkaiKeyboard');
      if (this.destroyed) {
        await this.ability.destroyPanel(created);
        return;
      }
      this.panel = created;
      created = null;
    } catch (_e) {
      if (created !== null && this.ability !== null) {
        try {
          await this.ability.destroyPanel(created);
        } catch (_ignored) {
          // Best-effort panel destroy on partial initialization failure.
        }
      }
      this.panel = null;
    }
  }

  onDestroy(): void {
    this.destroyed = true;
    this.modeReadSeq++;
    this.appearanceReadSeq++;
    if (this.ability !== null) {
      this.ability.off('inputStart', this.onInputStart);
      this.ability.off('inputStop', this.onInputStop);
      this.ability.off('keyboardShow', this.onKeyboardShow);
      this.ability.off('keyboardHide', this.onKeyboardHide);
      this.ability.off('securityModeChange', this.onSecurityModeChange);
      if (this.panel !== null) {
        const p = this.panel;
        this.panel = null;
        this.ability.destroyPanel(p);
      }
    }
    if (this.delegate !== null) {
      this.delegate.off('editorAttributeChanged', this.onEditorAttrChanged);
    }
    ImeBridge.shared.detachSession();
  }
}
