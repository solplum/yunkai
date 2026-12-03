import { PrivacyGate } from '../../memory/PrivacyGate';
import { DriverPoint } from '../protocol/Protocols';
import { ScreenGuard } from '../screen/ScreenLogic';

export type WriteActionKind = 'click' | 'swipe' | 'input_text' | 'back' | 'key';

export interface RecordedStep {
  stepIndex: number;
  bundleName: string;
  actionKind: WriteActionKind;
  targetText: string;
  targetCls: string;
  inputPreview: string;
  verifyOutcome: string;
  pitfallNote: string;
  toPoint?: DriverPoint;
  speed?: number;
  keyCode?: number;
  timestamp: number;
}

export class TrajectoryRecorder {
  private readonly steps: RecordedStep[] = [];
  private sensitiveEncountered: boolean = false;
  private primaryBundle: string = '';

  static redactField(raw: string): string {
    if (raw === '') {
      return '';
    }
    let clean = PrivacyGate.redact(raw, 'strict');
    clean = clean
      .replace(/@\(\s*-?\d+\s*,\s*-?\d+\s*\)/g, '')
      .replace(/bounds\s*=\s*(?:\[[^\]]*\])+/gi, '')
      .trim();
    return clean;
  }

  markSensitiveEncountered(): void {
    this.sensitiveEncountered = true;
  }

  hasSensitiveEncountered(): boolean {
    return this.sensitiveEncountered;
  }

  getPrimaryBundle(): string {
    return this.primaryBundle;
  }

  record(
    stepIndex: number,
    bundleName: string,
    actionKind: WriteActionKind,
    targetText: string,
    targetCls: string,
    inputText: string,
    verifyOutcome: string,
    pitfallNote: string,
    toPoint?: DriverPoint,
    speed?: number,
    keyCode?: number
  ): void {
    if (this.primaryBundle === '' && bundleName !== '') {
      this.primaryBundle = bundleName;
    }
    if (verifyOutcome === 'SECURE_BLOCKED' ||
      ScreenGuard.hasSensitive(targetText) ||
      (actionKind === 'input_text' && (ScreenGuard.hasSensitive(inputText) || PrivacyGate.check(inputText, 'strict') !== null))) {
      this.sensitiveEncountered = true;
    }
    // Parameterize input_text as a non-literal slot so PII/credentials are never stored in distilled skills.
    const slotPreview = actionKind === 'input_text' && inputText !== '' ? '{{input_slot}}' : '';
    this.steps.push({
      stepIndex: stepIndex,
      bundleName: bundleName,
      actionKind: actionKind,
      targetText: TrajectoryRecorder.redactField(targetText),
      targetCls: TrajectoryRecorder.redactField(targetCls),
      inputPreview: slotPreview,
      verifyOutcome: verifyOutcome,
      pitfallNote: TrajectoryRecorder.redactField(pitfallNote),
      toPoint: toPoint,
      speed: speed,
      keyCode: keyCode,
      timestamp: Date.now()
    });
  }

  getSteps(): RecordedStep[] {
    return this.steps.slice();
  }
}
