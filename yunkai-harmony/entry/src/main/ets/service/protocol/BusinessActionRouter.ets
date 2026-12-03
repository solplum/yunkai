import { common, Want } from '@kit.AbilityKit';
import { TaskOperationRepo, TaskOperationRecord } from '../../store/TaskOperationRepo';
import {
  ActionReceiptState,
  BusinessActionReceipt,
  BusinessActionRequest
} from './Protocols';

export interface BusinessActionOutcome {
  ok: boolean;
  opId: string;
  finalState: ActionReceiptState;
  detail: string;
  blockedByUnknownLock: boolean;
  deduplicated?: boolean;
}

export interface BusinessActionExecResult {
  accepted: boolean;
  landed: boolean;
  completed: boolean;
  detail: string;
  resolvedTargetBundle?: string;
}

export type BusinessActionExecutor = (req: BusinessActionRequest) => Promise<BusinessActionExecResult>;

export class BusinessActionRouter {
  private static execQueue: Promise<void> = Promise.resolve();

  private static enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const next = BusinessActionRouter.execQueue.then(fn, fn);
    BusinessActionRouter.execQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  static async execute(
    ctx: common.Context,
    req: BusinessActionRequest,
    executor?: BusinessActionExecutor
  ): Promise<BusinessActionOutcome> {
    return await BusinessActionRouter.enqueue<BusinessActionOutcome>(async (): Promise<BusinessActionOutcome> => {
      await TaskOperationRepo.ensureRecovered(ctx);
      if (await TaskOperationRepo.isLocked(ctx)) {
        return {
          ok: false,
          opId: '',
          finalState: 'UNKNOWN',
          detail: '存在未确认的崩溃残留操作（UNKNOWN 锁定），已禁止自动重放；请先人工核实后解锁',
          blockedByUnknownLock: true
        };
      }

      const idempKey = req.idempotencyKey !== undefined ? req.idempotencyKey.trim() : '';
      if (idempKey !== '') {
        const existing = await TaskOperationRepo.findByIdempotencyKey(ctx, idempKey);
        if (existing !== null && existing.state !== 'FAILED' && existing.state !== 'RESOLVED') {
          if (existing.state === 'COMPLETED' || existing.state === 'LANDED') {
            return {
              ok: true,
              opId: existing.opId,
              finalState: existing.state,
              detail: `命中幂等键 ${idempKey}，复用既有结果（未重复执行）`,
              blockedByUnknownLock: false,
              deduplicated: true
            };
          }
          return {
            ok: false,
            opId: existing.opId,
            finalState: 'UNKNOWN',
            detail: `命中在途幂等键 ${idempKey}（state=${existing.state}），禁止重复执行`,
            blockedByUnknownLock: false,
            deduplicated: true
          };
        }
      }

      const opId = `${req.planId}-${req.stepIndex}-${Date.now()}`;
      const op: TaskOperationRecord = {
        opId: opId,
        planId: req.planId,
        stepIndex: req.stepIndex,
        targetBundle: req.targetBundle,
        actionType: req.kind,
        state: 'PENDING',
        idempotencyKey: idempKey !== '' ? idempKey : opId,
        createdAt: Date.now(),
        updatedAt: Date.now()
      };
      await TaskOperationRepo.arm(ctx, op);

      const execFn: BusinessActionExecutor = executor !== undefined
        ? executor
        : (r: BusinessActionRequest): Promise<BusinessActionExecResult> => BusinessActionRouter.runSystemAction(ctx, r);

      try {
        const res = await execFn(req);
        const receiptBundle = res.resolvedTargetBundle !== undefined ? res.resolvedTargetBundle : req.targetBundle;
        if (!res.accepted) {
          await TaskOperationRepo.transition(ctx, opId, 'FAILED');
          await BusinessActionRouter.emitReceipt(ctx, opId, req, receiptBundle, 'FAILED', res.detail);
          return { ok: false, opId: opId, finalState: 'FAILED', detail: res.detail, blockedByUnknownLock: false };
        }

        await TaskOperationRepo.transition(ctx, opId, 'ACCEPTED');
        await BusinessActionRouter.emitReceipt(ctx, opId, req, receiptBundle, 'ACCEPTED', res.detail);

        if (!res.landed) {
          await TaskOperationRepo.transition(ctx, opId, 'UNKNOWN');
          await BusinessActionRouter.emitReceipt(ctx, opId, req, receiptBundle, 'UNKNOWN', '已受理但未确认落页，锁入 UNKNOWN');
          return { ok: false, opId: opId, finalState: 'UNKNOWN', detail: res.detail, blockedByUnknownLock: false };
        }

        await TaskOperationRepo.transition(ctx, opId, 'LANDED');
        await BusinessActionRouter.emitReceipt(ctx, opId, req, receiptBundle, 'LANDED', res.detail);

        if (!res.completed) {
          return { ok: true, opId: opId, finalState: 'LANDED', detail: res.detail, blockedByUnknownLock: false };
        }

        await TaskOperationRepo.transition(ctx, opId, 'COMPLETED');
        await BusinessActionRouter.emitReceipt(ctx, opId, req, receiptBundle, 'COMPLETED', res.detail);
        return { ok: true, opId: opId, finalState: 'COMPLETED', detail: res.detail, blockedByUnknownLock: false };
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        await TaskOperationRepo.transition(ctx, opId, 'UNKNOWN');
        await BusinessActionRouter.emitReceipt(ctx, opId, req, req.targetBundle, 'UNKNOWN', `执行异常: ${msg}`);
        return { ok: false, opId: opId, finalState: 'UNKNOWN', detail: msg, blockedByUnknownLock: false };
      }
    });
  }

  private static async emitReceipt(
    ctx: common.Context,
    opId: string,
    req: BusinessActionRequest,
    bundle: string,
    state: ActionReceiptState,
    detail: string
  ): Promise<void> {
    const receipt: BusinessActionReceipt = {
      opId: opId,
      planId: req.planId,
      stepIndex: req.stepIndex,
      track: 'BUSINESS',
      actionType: req.kind,
      targetBundle: bundle,
      receiptState: state,
      detail: detail,
      createdAt: Date.now()
    };
    await TaskOperationRepo.recordReceipt(ctx, receipt);
  }

  // Track-A system launcher only confirms AMS acceptance & handoff (ACCEPTED/LANDED); it never fabricates COMPLETED
  // without a real verifier, nor attributes an implicit openLink handler to an unverified targetBundle.
  private static async runSystemAction(
    ctx: common.Context,
    req: BusinessActionRequest
  ): Promise<BusinessActionExecResult> {
    const uiCtx = ctx as common.UIAbilityContext;
    if (uiCtx === undefined || typeof uiCtx.startAbility !== 'function') {
      return { accepted: false, landed: false, completed: false, detail: '当前上下文不支持 UIAbility 启动能力' };
    }
    if (req.kind === 'open_url' || req.kind === 'app_linking') {
      const uri = req.uri !== undefined ? req.uri.trim() : '';
      if (uri === '') {
        return { accepted: false, landed: false, completed: false, detail: '缺少目标 URI' };
      }
      await uiCtx.openLink(uri, { appLinkingOnly: req.kind === 'app_linking' });
      return {
        accepted: true,
        landed: true,
        completed: false,
        resolvedTargetBundle: 'system:link',
        detail: `系统已受理链接拉起 ${uri}`
      };
    }
    if (req.kind === 'open_settings') {
      const want: Want = {
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: req.uri
      };
      await uiCtx.startAbility(want);
      return {
        accepted: true,
        landed: true,
        completed: false,
        resolvedTargetBundle: 'com.huawei.hmos.settings',
        detail: '系统已启动设置页'
      };
    }
    if (req.kind === 'open_ability') {
      if (req.targetBundle === '') {
        return { accepted: false, landed: false, completed: false, detail: '缺少 targetBundle' };
      }
      const want: Want = {
        bundleName: req.targetBundle,
        abilityName: req.targetAbility !== undefined && req.targetAbility !== '' ? req.targetAbility : 'EntryAbility',
        uri: req.uri
      };
      await uiCtx.startAbility(want);
      return {
        accepted: true,
        landed: true,
        completed: false,
        resolvedTargetBundle: req.targetBundle,
        detail: `系统已受理启动 ${req.targetBundle}`
      };
    }
    return { accepted: false, landed: false, completed: false, detail: `不支持的动作类型: ${req.kind}` };
  }
}
