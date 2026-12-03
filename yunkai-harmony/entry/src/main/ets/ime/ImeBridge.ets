import { ImeSafetyGuard, ImeSecurityMode } from './ImeSafetyGuard';

export const IME_STORAGE_EPOCH: string = 'yunkaiImeEpoch';
export const IME_STORAGE_SENSITIVE: string = 'yunkaiImeSensitive';
export const IME_STORAGE_MODE: string = 'yunkaiImeMode';
export const IME_STORAGE_SYS_MODE: string = 'yunkaiImeSystemMode';
export const IME_STORAGE_ATTACHED: string = 'yunkaiImeAttached';

export interface ImeClientAdapter {
  insertText(text: string): Promise<boolean>;
  deleteForward(length: number): Promise<boolean>;
  sendKeyFunction(action: number): Promise<boolean>;
  hideKeyboard(): Promise<void>;
}

export class ImeBridge {
  static readonly shared: ImeBridge = new ImeBridge();

  readonly guard: ImeSafetyGuard = new ImeSafetyGuard();
  private client: ImeClientAdapter | null = null;
  private onHideCb: (() => void) | null = null;
  private bindingSeq: number = 0;

  hasClient(): boolean {
    return this.client !== null && this.guard.isAttached();
  }

  getClient(): ImeClientAdapter | null {
    return this.client;
  }

  getBindingSeq(): number {
    return this.bindingSeq;
  }

  setSecurityMode(mode: string): ImeSecurityMode {
    const clean = this.guard.setSecurityMode(mode);
    this.syncStorage();
    return clean;
  }

  setSystemSecurityMode(mode: ImeSecurityMode): void {
    this.guard.setSystemSecurityMode(mode);
    this.syncStorage();
  }

  // Synchronously invalidates prior editor/client so in-flight async awaits cannot resurrect a retired editor.
  beginBindingSequence(): number {
    this.bindingSeq++;
    this.client = null;
    this.onHideCb = null;
    this.guard.invalidatePendingBinding();
    this.syncStorage();
    return this.bindingSeq;
  }

  commitBindingSequence(
    seq: number,
    client: ImeClientAdapter,
    pattern: number,
    bundleName: string = '',
    onHide?: () => void
  ): number {
    if (seq !== this.bindingSeq) {
      return -1;
    }
    this.client = client;
    this.onHideCb = onHide !== undefined ? onHide : null;
    const epoch = this.guard.onInputStart(pattern, bundleName);
    this.syncStorage();
    return epoch;
  }

  attachSession(
    client: ImeClientAdapter,
    pattern: number,
    bundleName: string = '',
    onHide?: () => void
  ): number {
    const seq = this.beginBindingSequence();
    return this.commitBindingSequence(seq, client, pattern, bundleName, onHide);
  }

  onEditorAttributeChanged(pattern: number, bundleName?: string): number {
    const epoch = this.guard.onEditorAttributeChanged(pattern, bundleName);
    this.syncStorage();
    return epoch;
  }

  detachSession(): number {
    this.bindingSeq++;
    this.client = null;
    this.onHideCb = null;
    const epoch = this.guard.onInputStop();
    this.syncStorage();
    return epoch;
  }

  async hidePanel(): Promise<void> {
    if (this.client !== null) {
      await this.client.hideKeyboard();
    } else if (this.onHideCb !== null) {
      this.onHideCb();
    }
  }

  private syncStorage(): void {
    try {
      AppStorage.setOrCreate(IME_STORAGE_EPOCH, this.guard.getEpoch());
      AppStorage.setOrCreate(IME_STORAGE_SENSITIVE, this.guard.isCurrentEditorSensitive());
      AppStorage.setOrCreate(IME_STORAGE_MODE, this.guard.getEffectiveSecurityMode());
      AppStorage.setOrCreate(IME_STORAGE_SYS_MODE, this.guard.getSystemSecurityMode());
      AppStorage.setOrCreate(IME_STORAGE_ATTACHED, this.guard.isAttached());
    } catch (_e) {
      // Pure unit test contexts may run outside UIAbilityStage without initialized AppStorage.
    }
  }
}
