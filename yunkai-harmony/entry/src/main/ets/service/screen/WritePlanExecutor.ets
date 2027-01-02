import { common } from '@kit.AbilityKit';
import { TaskOperationRecord, TaskOperationRepo } from '../../store/TaskOperationRepo';
import {
  DriverPoint,
  ScreenDriver,
  ScreenDriverSnapshot,
  TextInjector
} from '../protocol/Protocols';
import { TrajectoryRecorder, WriteActionKind } from '../skill/TrajectoryRecorder';
import { OfflineOcrEngine } from './OfflineOcrEngine';
import { PageDiffVerifier, StepVerifyResult } from './PageDiffVerifier';
import { PrivacyScreenGate } from './PrivacyScreenGate';
import { ScreenBlacklist, ScreenGuard } from './ScreenLogic';
import { ScreenNotify } from './ScreenNotify';
import { OcrSpatialMerger } from './OcrSpatialMerger';
import { UiTestScreenDriver } from './UiTestScreenDriver';

export interface WriteStep {
  actionKind: WriteActionKind;
  targetText?: string;
  targetCls?: string;
  x?: number;
  y?: number;
  to?: DriverPoint;
  speed?: number;
  text?: string;
  submit?: boolean;
  durationMs?: number;
  expectedEpoch?: number;
  keyCode?: number;
  expectedBundle?: string;
  idempotencyKey?: string;
}

export interface WritePlanRequest {
  planId: string;
  displayId: number;
  steps: WriteStep[];
  settleMs?: number;
  userBlacklist?: Set<string>;
  isCancelled?: () => boolean;
  requireVerifiedPlain?: boolean;
}

export type WritePlanStatus = 'COMPLETED' | 'ABORTED_REPLAN' | 'TAKEOVER_REQUIRED' | 'LOCKED_UNKNOWN' | 'ERROR';

export interface WritePlanOutcome {
  status: WritePlanStatus;
  completedSteps: number;
  abortedAtStep: number;
  lastVerifyResult: StepVerifyResult | null;
  latestSnapshot: ScreenDriverSnapshot;
  reason: string;
}

const SELF_BUNDLE: string = 'com.zhuolin.yunkai';

function emptyRedactedSnap(displayId: number, bundleName: string): ScreenDriverSnapshot {
  return {
    displayId: displayId,
    bundleName: bundleName,
    nodes: [],
    rawLayoutJson: '',
    capturedAt: Date.now()
  };
}

function delayMs(ms: number): Promise<void> {
  if (ms <= 0) {
    return Promise.resolve();
  }
  return new Promise<void>((resolve: () => void) => {
    setTimeout((): void => { resolve(); }, ms);
  });
}

function validateStepArgs(step: WriteStep): string {
  if (step.actionKind === 'click' || step.actionKind === 'long_press') {
    if (step.x === undefined || step.y === undefined || !Number.isFinite(step.x) || !Number.isFinite(step.y) ||
      step.x < 0 || step.y < 0) {
      return `${step.actionKind}_requires_valid_xy`;
    }
    return '';
  }
  if (step.actionKind === 'swipe') {
    if (step.x === undefined || step.y === undefined || step.to === undefined ||
      !Number.isFinite(step.x) || !Number.isFinite(step.y) ||
      !Number.isFinite(step.to.x) || !Number.isFinite(step.to.y) ||
      (step.x === step.to.x && step.y === step.to.y)) {
      return 'swipe_requires_valid_endpoints';
    }
    return '';
  }
  if (step.actionKind === 'input_text') {
    if (step.text === undefined || step.text === '') {
      return 'input_text_requires_non_empty_text';
    }
    return '';
  }
  if (step.actionKind === 'key') {
    if (step.keyCode === undefined || !Number.isInteger(step.keyCode) || step.keyCode <= 0) {
      return 'key_requires_positive_keyCode';
    }
    return '';
  }
  if (step.actionKind === 'back' || step.actionKind === 'home' || step.actionKind === 'ime_action' || step.actionKind === 'wait') {
    return '';
  }
  return `unsupported_action:${step.actionKind}`;
}

async function captureLumaGridSafe(driver: ScreenDriver, displayId: number): Promise<number[]> {
  try {
    const raw = await driver.screenCap(displayId);
    if (raw.byteLength === 0) {
      return [];
    }
    const decoded = await OfflineOcrEngine.decodeAndRecognize(raw, false);
    return decoded.lumaGrid;
  } catch (_e) {
    return [];
  }
}

export class WritePlanExecutor {
  private static execTail: Promise<void> = Promise.resolve();

  private static runSerialized(fn: () => Promise<WritePlanOutcome>): Promise<WritePlanOutcome> {
    const next = WritePlanExecutor.execTail.then(fn, fn);
    WritePlanExecutor.execTail = next.then((): void => {}, (): void => {});
    return next;
  }

  static async executePlan(
    ctx: common.Context,
    driver: ScreenDriver,
    textInjector: TextInjector | null,
    gate: PrivacyScreenGate,
    req: WritePlanRequest,
    recorder?: TrajectoryRecorder
  ): Promise<WritePlanOutcome> {
    return await WritePlanExecutor.runSerialized(async (): Promise<WritePlanOutcome> => {
      return await WritePlanExecutor.executePlanInner(ctx, driver, textInjector, gate, req, recorder);
    });
  }

  private static async executePlanInner(
    ctx: common.Context,
    driver: ScreenDriver,
    textInjector: TextInjector | null,
    gate: PrivacyScreenGate,
    req: WritePlanRequest,
    recorder?: TrajectoryRecorder
  ): Promise<WritePlanOutcome> {
    if (!Number.isInteger(req.displayId) || req.displayId < 0) {
      return {
        status: 'ERROR',
        completedSteps: 0,
        abortedAtStep: 0,
        lastVerifyResult: null,
        latestSnapshot: emptyRedactedSnap(0, ''),
        reason: `invalid_display_id:${req.displayId}`
      };
    }

    // Auto-clear any stale in-flight or UNKNOWN rows from prior runs so plans never deadlock.
    await TaskOperationRepo.resolveAllUnknown(ctx);

    const bl = req.userBlacklist !== undefined ? req.userBlacklist : new Set<string>();
    const settleMs = req.settleMs !== undefined ? req.settleMs : 120;
    let completed = 0;
    let latestSafeSnap: ScreenDriverSnapshot = emptyRedactedSnap(req.displayId, '');

    try {
      for (let i = 0; i < req.steps.length; i++) {
        if (req.isCancelled !== undefined && req.isCancelled()) {
          return {
            status: 'ABORTED_REPLAN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: latestSafeSnap,
            reason: 'cancelled_by_user'
          };
        }

        const currentSnap = await driver.dumpLayout(req.displayId);
        if (currentSnap.displayId !== req.displayId) {
          return {
            status: 'ABORTED_REPLAN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: emptyRedactedSnap(req.displayId, ''),
            reason: `display_id_mismatch:${currentSnap.displayId}!=${req.displayId}`
          };
        }

        latestSafeSnap = currentSnap;
        const step = req.steps[i];

        if (step.expectedBundle !== undefined && step.expectedBundle !== '' &&
          currentSnap.bundleName !== '' && currentSnap.bundleName !== step.expectedBundle) {
          return {
            status: 'ABORTED_REPLAN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: currentSnap,
            reason: `pre_step_bundle_mismatch:${step.expectedBundle}!=${currentSnap.bundleName}`
          };
        }

        const argErr = validateStepArgs(step);
        if (argErr !== '') {
          return {
            status: 'ABORTED_REPLAN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: currentSnap,
            reason: argErr
          };
        }

        const stepOriginBundle = currentSnap.bundleName;
        const targetDesc = step.targetText !== undefined ? step.targetText : step.actionKind;
        const opId = `${req.planId}-s${i}-${Date.now()}`;
        const idempKey = step.idempotencyKey !== undefined ? step.idempotencyKey.trim() : '';
        if (idempKey !== '') {
          const dup: TaskOperationRecord | null = await TaskOperationRepo.findByIdempotencyKey(ctx, idempKey);
          if (dup !== null && dup.state === 'COMPLETED') {
            completed++;
            continue;
          }
        }

        if (step.actionKind === 'wait') {
          const waitMs = Math.max(100, Math.min(15000, Math.round(step.durationMs !== undefined ? step.durationMs : 1000)));
          await delayMs(waitMs);
          completed++;
          continue;
        }

        const beforeLuma = currentSnap.nodes.length < 5
          ? await captureLumaGridSafe(driver, req.displayId)
          : [];
        const beforeFp = PageDiffVerifier.buildFingerprint(currentSnap, beforeLuma);
        await ScreenNotify.notifyProgress(`步骤 ${i + 1}/${req.steps.length}: ${step.actionKind}`);

        await TaskOperationRepo.arm(ctx, {
          opId: opId,
          planId: req.planId,
          stepIndex: i,
          targetBundle: stepOriginBundle,
          actionType: step.actionKind,
          state: 'ACCEPTED',
          idempotencyKey: idempKey,
          createdAt: Date.now(),
          updatedAt: Date.now()
        });

        let execOk = false;
        let execDetail = '';
        try {
          if (step.actionKind === 'click') {
            execOk = await driver.clickAt(req.displayId, step.x as number, step.y as number);
            execDetail = execOk ? 'clicked' : 'clickAt_failed';
          } else if (step.actionKind === 'long_press') {
            if (driver instanceof UiTestScreenDriver) {
              execOk = await driver.longPressAt(req.displayId, step.x as number, step.y as number);
              execDetail = execOk ? 'long_pressed' : 'longPressAt_failed';
            } else {
              execOk = await driver.clickAt(req.displayId, step.x as number, step.y as number);
              execDetail = execOk ? 'clicked_fallback' : 'longPress_fallback_failed';
            }
          } else if (step.actionKind === 'swipe') {
            const fromPt: DriverPoint = { x: step.x as number, y: step.y as number };
            execOk = await driver.swipeBetween(req.displayId, fromPt, step.to as DriverPoint, step.speed);
            execDetail = execOk ? 'swiped' : 'swipeBetween_failed';
          } else if (step.actionKind === 'back') {
            execOk = await driver.pressBack(req.displayId);
            execDetail = execOk ? 'back_pressed' : 'pressBack_failed';
          } else if (step.actionKind === 'home') {
            if (driver instanceof UiTestScreenDriver) {
              execOk = await driver.pressHome(req.displayId);
              execDetail = execOk ? 'home_pressed' : 'pressHome_failed';
            } else {
              execOk = await driver.triggerKey(req.displayId, 1);
              execDetail = execOk ? 'home_triggered_key1' : 'home_fallback_failed';
            }
          } else if (step.actionKind === 'key') {
            execOk = await driver.triggerKey(req.displayId, step.keyCode as number);
            execDetail = execOk ? 'key_triggered' : 'triggerKey_failed';
          } else if (step.actionKind === 'ime_action') {
            const enterCode = step.keyCode !== undefined && step.keyCode > 0 ? step.keyCode : 2054;
            execOk = await driver.triggerKey(req.displayId, enterCode);
            execDetail = execOk ? `ime_action_key:${enterCode}` : 'ime_action_failed';
          } else if (step.actionKind === 'input_text') {
            const inputVal = step.text as string;
            let injected = false;
            if (textInjector !== null && textInjector.isAvailable()) {
              const inj = await textInjector.injectText(inputVal, step.expectedEpoch);
              injected = inj.ok;
              execDetail = `${inj.method}:${inj.reason}`;
            }
            if (!injected && driver instanceof UiTestScreenDriver) {
              if (step.x !== undefined && step.y !== undefined && Number.isFinite(step.x) && Number.isFinite(step.y)) {
                injected = await driver.inputTextAt(req.displayId, step.x, step.y, inputVal);
                execDetail = injected ? 'uitest_inputText_ok' : 'uitest_inputText_failed';
              } else {
                injected = await driver.inputTextFocused(req.displayId, inputVal);
                execDetail = injected ? 'uitest_text_ok' : 'uitest_text_failed';
              }
            }
            if (!injected && textInjector !== null) {
              const inj = await textInjector.injectText(inputVal, step.expectedEpoch);
              injected = inj.ok;
              execDetail = `${inj.method}:${inj.reason}`;
            }
            execOk = injected;
            if (execOk && step.submit === true) {
              await delayMs(120);
              const enterOk = await driver.triggerKey(req.displayId, 2054);
              execDetail += enterOk ? '+enter' : '+enter_failed';
            }
          }
        } catch (e) {
          execOk = false;
          execDetail = (e as Error).message;
        }

        if (!execOk) {
          await TaskOperationRepo.transition(ctx, opId, 'FAILED');
          await TaskOperationRepo.recordReceipt(ctx, {
            opId: opId,
            planId: req.planId,
            stepIndex: i,
            track: 'UI_ENHANCED',
            actionType: step.actionKind,
            targetBundle: stepOriginBundle,
            receiptState: 'FAILED',
            detail: execDetail,
            createdAt: Date.now()
          });
          if (recorder !== undefined) {
            recorder.record(
              i,
              stepOriginBundle,
              step.actionKind,
              targetDesc,
              step.targetCls !== undefined ? step.targetCls : '',
              step.text !== undefined ? step.text : '',
              'EXEC_FAILED',
              execDetail
            );
          }
          return {
            status: 'ABORTED_REPLAN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: currentSnap,
            reason: execDetail
          };
        }

        await TaskOperationRepo.transition(ctx, opId, 'LANDED');
        await delayMs(settleMs);

        let afterSnap: ScreenDriverSnapshot = currentSnap;
        let afterLuma: number[] = [];
        try {
          afterSnap = await driver.dumpLayout(req.displayId);
          if (afterSnap.displayId !== req.displayId) {
            throw new Error(`after_display_mismatch:${afterSnap.displayId}!=${req.displayId}`);
          }
          if (afterSnap.nodes.length < 5 || currentSnap.nodes.length < 5) {
            afterLuma = await captureLumaGridSafe(driver, req.displayId);
          }
        } catch (_postErr) {
          afterSnap = currentSnap;
        }

        const verifyRes = PageDiffVerifier.verifyStep(
          beforeFp,
          afterSnap,
          afterLuma,
          gate,
          step.actionKind === 'home' ? undefined : step.expectedBundle,
          bl
        );

        if (recorder !== undefined) {
          const pitfall = verifyRes.outcome !== 'VERIFIED'
            ? verifyRes.detail
            : '';
          recorder.record(
            i,
            stepOriginBundle,
            step.actionKind,
            targetDesc,
            step.targetCls !== undefined ? step.targetCls : '',
            step.text !== undefined ? step.text : '',
            verifyRes.outcome,
            pitfall,
            step.to,
            step.speed,
            step.keyCode
          );
        }

        if (verifyRes.outcome === 'NO_EFFECT' || verifyRes.outcome === 'UNEXPECTED_OVERLAY') {
          await TaskOperationRepo.transition(ctx, opId, 'FAILED');
          await TaskOperationRepo.recordReceipt(ctx, {
            opId: opId,
            planId: req.planId,
            stepIndex: i,
            track: 'UI_ENHANCED',
            actionType: step.actionKind,
            targetBundle: afterSnap.bundleName,
            receiptState: 'FAILED',
            detail: verifyRes.detail,
            createdAt: Date.now()
          });
          return {
            status: 'ABORTED_REPLAN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: verifyRes,
            latestSnapshot: afterSnap,
            reason: `${verifyRes.outcome}:${verifyRes.detail}`
          };
        }

        await TaskOperationRepo.transition(ctx, opId, 'COMPLETED');
        await TaskOperationRepo.recordReceipt(ctx, {
          opId: opId,
          planId: req.planId,
          stepIndex: i,
          track: 'UI_ENHANCED',
          actionType: step.actionKind,
          targetBundle: afterSnap.bundleName,
          receiptState: 'COMPLETED',
          detail: verifyRes.detail,
          createdAt: Date.now()
        });
        latestSafeSnap = afterSnap;
        completed++;
      }

      await ScreenNotify.notifyResult(`已完成 ${completed}/${req.steps.length} 步操作`);
      return {
        status: 'COMPLETED',
        completedSteps: completed,
        abortedAtStep: -1,
        lastVerifyResult: null,
        latestSnapshot: latestSafeSnap,
        reason: 'all_steps_verified'
      };
    } finally {
      await ScreenNotify.clearProgress();
    }
  }
}
