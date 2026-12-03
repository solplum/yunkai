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
  if (step.actionKind === 'click') {
    if (step.x === undefined || step.y === undefined || !Number.isFinite(step.x) || !Number.isFinite(step.y) ||
      step.x < 0 || step.y < 0) {
      return 'click_requires_valid_xy';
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
  if (step.actionKind === 'back') {
    return '';
  }
  return `unsupported_action:${step.actionKind}`;
}

function isSelfApprovalRisk(bundleName: string, snap: ScreenDriverSnapshot, step: WriteStep): boolean {
  if (bundleName !== SELF_BUNDLE) {
    return false;
  }
  if (step.targetText !== undefined && (step.targetText.includes('通过启用') || step.targetText.includes('完整 FULL'))) {
    return true;
  }
  for (let i = 0; i < snap.nodes.length; i++) {
    const n = snap.nodes[i];
    if (n.text === '通过启用' || n.text === '待审核') {
      return true;
    }
  }
  return false;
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

    await TaskOperationRepo.ensureRecovered(ctx);
    const unknownOps = await TaskOperationRepo.listUnknown(ctx);
    if (unknownOps.length > 0) {
      const ids: string[] = [];
      for (let k = 0; k < Math.min(3, unknownOps.length); k++) {
        ids.push(unknownOps[k].opId);
      }
      return {
        status: 'LOCKED_UNKNOWN',
        completedSteps: 0,
        abortedAtStep: -1,
        lastVerifyResult: null,
        latestSnapshot: emptyRedactedSnap(req.displayId, ''),
        reason: `pending_unknown_ops:${ids.join(',')}`
      };
    }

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

        if (gate.isHardwarePrivacyActive() || gate.getState() === 'KNOWN_SENSITIVE' ||
          (req.requireVerifiedPlain === true && gate.getState() !== 'VERIFIED_PLAIN')) {
          await ScreenNotify.notifyTakeover(gate.getLastReason());
          return {
            status: 'TAKEOVER_REQUIRED',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: emptyRedactedSnap(req.displayId, latestSafeSnap.bundleName),
            reason: gate.getLastReason()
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
        if (ScreenBlacklist.isBlocked(currentSnap.bundleName, bl) ||
          OcrSpatialMerger.hasSensitiveContent(currentSnap.bundleName, currentSnap.nodes, [], bl)) {
          gate.markBlocked(`pre_step_sensitive:${currentSnap.bundleName}`);
          await ScreenNotify.notifyTakeover(`检测到敏感界面：${currentSnap.bundleName}`);
          return {
            status: 'TAKEOVER_REQUIRED',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: emptyRedactedSnap(req.displayId, currentSnap.bundleName),
            reason: 'pre_step_sensitive_blocked'
          };
        }

        latestSafeSnap = currentSnap;
        const step = req.steps[i];

        if (isSelfApprovalRisk(currentSnap.bundleName, currentSnap, step)) {
          gate.markBlocked('self_approval_blocked');
          await ScreenNotify.notifyTakeover('禁止自动审批或修改云开自身安全策略');
          return {
            status: 'TAKEOVER_REQUIRED',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: emptyRedactedSnap(req.displayId, currentSnap.bundleName),
            reason: 'self_approval_blocked'
          };
        }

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
          if (dup !== null) {
            if (dup.state === 'COMPLETED') {
              completed++;
              continue;
            }
            if (dup.state === 'ACCEPTED' || dup.state === 'LANDED' || dup.state === 'UNKNOWN') {
              return {
                status: 'LOCKED_UNKNOWN',
                completedSteps: completed,
                abortedAtStep: i,
                lastVerifyResult: null,
                latestSnapshot: currentSnap,
                reason: `in_flight_or_unknown_idempotency_key:${idempKey}`
              };
            }
          }
        }

        const beforeLuma = await captureLumaGridSafe(driver, req.displayId);
        const beforeFp = PageDiffVerifier.buildFingerprint(currentSnap, beforeLuma);
        // Never leak raw targetText to lock-screen / system notification center.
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
        let execUncertain = false;
        let execDetail = '';
        try {
          if (step.actionKind === 'click') {
            execOk = await driver.clickAt(req.displayId, step.x as number, step.y as number);
            execDetail = execOk ? 'clicked' : 'clickAt_failed';
          } else if (step.actionKind === 'swipe') {
            const fromPt: DriverPoint = { x: step.x as number, y: step.y as number };
            execOk = await driver.swipeBetween(req.displayId, fromPt, step.to as DriverPoint, step.speed);
            execDetail = execOk ? 'swiped' : 'swipeBetween_failed';
          } else if (step.actionKind === 'back') {
            execOk = await driver.pressBack(req.displayId);
            execDetail = execOk ? 'back_pressed' : 'pressBack_failed';
          } else if (step.actionKind === 'key') {
            execOk = await driver.triggerKey(req.displayId, step.keyCode as number);
            execDetail = execOk ? 'key_triggered' : 'triggerKey_failed';
          } else if (step.actionKind === 'input_text') {
            if (textInjector === null) {
              execOk = false;
              execDetail = 'ime_injector_unavailable';
            } else {
              const inj = await textInjector.injectText(step.text as string, step.expectedEpoch);
              execOk = inj.ok;
              execDetail = `${inj.method}:${inj.reason}`;
            }
          }
          if (!execOk && driver instanceof UiTestScreenDriver && driver.wasLastActionUncertain()) {
            execUncertain = true;
          }
        } catch (e) {
          execOk = false;
          execUncertain = true;
          execDetail = (e as Error).message;
        }

        if (!execOk) {
          const nextOpState = execUncertain ? 'UNKNOWN' : 'FAILED';
          await TaskOperationRepo.transition(ctx, opId, nextOpState);
          await TaskOperationRepo.recordReceipt(ctx, {
            opId: opId,
            planId: req.planId,
            stepIndex: i,
            track: 'UI_ENHANCED',
            actionType: step.actionKind,
            targetBundle: stepOriginBundle,
            receiptState: execUncertain ? 'LANDED' : 'FAILED',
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
              execUncertain ? 'UNCERTAIN_LOCKED' : 'EXEC_FAILED',
              execDetail
            );
          }
          if (execUncertain) {
            return {
              status: 'LOCKED_UNKNOWN',
              completedSteps: completed,
              abortedAtStep: i,
              lastVerifyResult: null,
              latestSnapshot: currentSnap,
              reason: `uncertain_write_locked:${opId}:${execDetail}`
            };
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

        let afterSnap: ScreenDriverSnapshot;
        let afterLuma: number[] = [];
        try {
          afterSnap = await driver.dumpLayout(req.displayId);
          if (afterSnap.displayId !== req.displayId) {
            throw new Error(`after_display_mismatch:${afterSnap.displayId}!=${req.displayId}`);
          }
          afterLuma = await captureLumaGridSafe(driver, req.displayId);
        } catch (postErr) {
          await TaskOperationRepo.transition(ctx, opId, 'UNKNOWN');
          await TaskOperationRepo.recordReceipt(ctx, {
            opId: opId,
            planId: req.planId,
            stepIndex: i,
            track: 'UI_ENHANCED',
            actionType: step.actionKind,
            targetBundle: stepOriginBundle,
            receiptState: 'LANDED',
            detail: `post_land_verify_error:${(postErr as Error).message}`,
            createdAt: Date.now()
          });
          return {
            status: 'LOCKED_UNKNOWN',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: null,
            latestSnapshot: currentSnap,
            reason: `post_land_uncertain:${opId}`
          };
        }

        const verifyRes = PageDiffVerifier.verifyStep(
          beforeFp,
          afterSnap,
          afterLuma,
          gate,
          step.expectedBundle,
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

        if (verifyRes.outcome === 'SECURE_BLOCKED') {
          gate.markBlocked(verifyRes.detail);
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
          await ScreenNotify.notifyTakeover(verifyRes.detail);
          return {
            status: 'TAKEOVER_REQUIRED',
            completedSteps: completed,
            abortedAtStep: i,
            lastVerifyResult: verifyRes,
            latestSnapshot: emptyRedactedSnap(req.displayId, afterSnap.bundleName),
            reason: verifyRes.detail
          };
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
