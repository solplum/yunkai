export type ImeSecurityMode = 'BASIC' | 'FULL';

export interface ImeInjectPermission {
  allowed: boolean;
  reason: string;
}

export const IME_PATTERN_UNAVAILABLE: number = -1;

// Explicitly known non-sensitive OpenHarmony EditorAttribute.inputPattern values.
const SAFE_EDITOR_PATTERNS: number[] = [
  0,  // PATTERN_NULL
  1,  // PATTERN_TEXT
  2,  // PATTERN_NUMBER
  3,  // PATTERN_PHONE
  4,  // PATTERN_DATETIME
  5,  // PATTERN_EMAIL
  6,  // PATTERN_URI
  10, // PATTERN_USER_NAME
  12  // PATTERN_NUMBER_DECIMAL
];

const DEFAULT_SENSITIVE_PATTERNS: number[] = [
  IME_PATTERN_UNAVAILABLE,
  7,  // PATTERN_PASSWORD
  8,  // PATTERN_PASSWORD_SCREEN_LOCK
  9,  // PATTERN_PASSWORD_NUMBER
  11, // PATTERN_NEW_PASSWORD
  13, // PATTERN_ONE_TIME_CODE
  15  // PATTERN_ONE_TIME_CODE_NUMBER (HarmonyOS 26.0.1+)
];

export class ImeSafetyGuard {
  private appSecurityMode: ImeSecurityMode = 'BASIC';
  private systemSecurityMode: ImeSecurityMode = 'BASIC';
  private editorEpoch: number = 0;
  private attached: boolean = false;
  private activePattern: number = IME_PATTERN_UNAVAILABLE;
  private activeBundle: string = '';
  private readonly sensitivePatterns: Set<number> = new Set<number>(DEFAULT_SENSITIVE_PATTERNS);
  private readonly safePatterns: Set<number> = new Set<number>(SAFE_EDITOR_PATTERNS);

  static sanitizeMode(raw: string): ImeSecurityMode {
    return raw.trim().toUpperCase() === 'FULL' ? 'FULL' : 'BASIC';
  }

  registerSensitivePatterns(patterns: number[]): void {
    for (let i = 0; i < patterns.length; i++) {
      if (!Number.isNaN(patterns[i]) && patterns[i] > 0) {
        this.sensitivePatterns.add(patterns[i]);
        this.safePatterns.delete(patterns[i]);
      }
    }
  }

  setSecurityMode(mode: string): ImeSecurityMode {
    this.appSecurityMode = ImeSafetyGuard.sanitizeMode(mode);
    return this.appSecurityMode;
  }

  getSecurityMode(): ImeSecurityMode {
    return this.appSecurityMode;
  }

  setSystemSecurityMode(mode: ImeSecurityMode): void {
    this.systemSecurityMode = mode;
  }

  getSystemSecurityMode(): ImeSecurityMode {
    return this.systemSecurityMode;
  }

  getEffectiveSecurityMode(): ImeSecurityMode {
    return (this.appSecurityMode === 'FULL' && this.systemSecurityMode === 'FULL') ? 'FULL' : 'BASIC';
  }

  getEpoch(): number {
    return this.editorEpoch;
  }

  isAttached(): boolean {
    return this.attached;
  }

  getActivePattern(): number {
    return this.activePattern;
  }

  getActiveBundle(): string {
    return this.activeBundle;
  }

  // Fail-closed: blocks denylisted patterns, unavailable (-1), and any unknown future pattern outside safe allowlist.
  isSensitivePattern(pattern: number): boolean {
    if (this.sensitivePatterns.has(pattern)) {
      return true;
    }
    return !this.safePatterns.has(pattern);
  }

  isCurrentEditorSensitive(): boolean {
    return this.attached && this.isSensitivePattern(this.activePattern);
  }

  invalidatePendingBinding(): number {
    this.attached = false;
    this.editorEpoch++;
    this.activePattern = IME_PATTERN_UNAVAILABLE;
    this.activeBundle = '';
    return this.editorEpoch;
  }

  onInputStart(pattern: number, bundleName: string = ''): number {
    this.attached = true;
    this.editorEpoch++;
    this.activePattern = pattern;
    this.activeBundle = bundleName;
    return this.editorEpoch;
  }

  onEditorAttributeChanged(pattern: number, bundleName?: string): number {
    this.editorEpoch++;
    this.activePattern = pattern;
    if (bundleName !== undefined) {
      this.activeBundle = bundleName;
    }
    return this.editorEpoch;
  }

  onInputStop(): number {
    this.attached = false;
    this.editorEpoch++;
    this.activePattern = IME_PATTERN_UNAVAILABLE;
    this.activeBundle = '';
    return this.editorEpoch;
  }

  canInject(expectedEpoch?: number, userInitiated: boolean = false): ImeInjectPermission {
    if (!this.attached) {
      return { allowed: false, reason: 'no_active_editor' };
    }
    if (this.isSensitivePattern(this.activePattern)) {
      return { allowed: false, reason: `sensitive_or_unknown_editor_pattern:${this.activePattern}` };
    }
    if (expectedEpoch !== undefined && expectedEpoch !== this.editorEpoch) {
      return { allowed: false, reason: `editor_epoch_mismatch:${expectedEpoch}!=${this.editorEpoch}` };
    }
    if (!userInitiated) {
      if (expectedEpoch === undefined) {
        return { allowed: false, reason: 'missing_editor_epoch_for_agent_injection' };
      }
      if (this.systemSecurityMode !== 'FULL') {
        return { allowed: false, reason: 'system_ime_basic_mode_blocks_agent_injection' };
      }
      if (this.appSecurityMode !== 'FULL') {
        return { allowed: false, reason: 'app_ime_basic_mode_blocks_agent_injection' };
      }
    }
    return { allowed: true, reason: 'ok' };
  }
}
