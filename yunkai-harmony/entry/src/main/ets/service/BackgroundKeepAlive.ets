// 后台保活管理器：优先申请 Continuous Task（BackgroundMode.DATA_TRANSFER），
// 失败时降级为 Transient Task（requestSuspendDelay），支持回前台刷新与幂等 stop。
// 提供 KeepAliveHooks 注入接口便于在单元测试中做确定性校验。
import { common, Want, wantAgent, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'yunkai_keepalive';

export type KeepAliveMode = 'idle' | 'continuous' | 'suspend_delay';

export interface KeepAliveHooks {
  startContinuous(): Promise<void>;
  stopContinuous(): Promise<void>;
  requestSuspendDelay(reason: string, onExpire: () => void): number;
  cancelSuspendDelay(requestId: number): void;
  subscribeContinuousCancel?(onCancel: () => void): void;
}

function formatError(err: Object | Error | undefined | null): string {
  if (err === undefined || err === null) {
    return 'unknown';
  }
  const be = err as BusinessError;
  if (typeof be.code === 'number') {
    const msg = typeof be.message === 'string' ? be.message : '';
    return `code=${be.code} msg=${msg}`;
  }
  if (err instanceof Error) {
    return err.message;
  }
  return String(err);
}

class SystemKeepAliveHooks implements KeepAliveHooks {
  private readonly ctx: common.UIAbilityContext;

  constructor(ctx: common.UIAbilityContext) {
    this.ctx = ctx;
  }

  async startContinuous(): Promise<void> {
    const targetWant: Want = {
      bundleName: this.ctx.abilityInfo.bundleName,
      abilityName: this.ctx.abilityInfo.name
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [targetWant],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent: WantAgent = await wantAgent.getWantAgent(info);
    await backgroundTaskManager.startBackgroundRunning(
      this.ctx,
      backgroundTaskManager.BackgroundMode.DATA_TRANSFER,
      agent
    );
  }

  async stopContinuous(): Promise<void> {
    await backgroundTaskManager.stopBackgroundRunning(this.ctx);
  }

  requestSuspendDelay(reason: string, onExpire: () => void): number {
    const delayInfo: backgroundTaskManager.DelaySuspendInfo = backgroundTaskManager.requestSuspendDelay(reason, onExpire);
    return delayInfo.requestId;
  }

  cancelSuspendDelay(requestId: number): void {
    backgroundTaskManager.cancelSuspendDelay(requestId);
  }

  subscribeContinuousCancel(onCancel: () => void): void {
    try {
      backgroundTaskManager.on('continuousTaskCancel', (_info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
        onCancel();
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'subscribeContinuousCancel unsupported: %{public}s', formatError(e as Object));
    }
  }
}

export class BackgroundKeepAlive {
  private readonly hooks: KeepAliveHooks;
  private active: boolean = false;
  private continuousActive: boolean = false;
  private suspendDelayId: number = -1;
  private mode: KeepAliveMode = 'idle';
  private lastReason: string = 'yunkai-agent-loop';
  private lastError: string = '';
  private epoch: number = 0;
  private opTail: Promise<void> = Promise.resolve();
  private cancelSubscribed: boolean = false;

  constructor(hooks: KeepAliveHooks) {
    this.hooks = hooks;
  }

  private runSerialized<T>(fn: () => Promise<T>): Promise<T> {
    const next: Promise<T> = this.opTail.then(fn, fn);
    this.opTail = next.then((): void => {}, (): void => {});
    return next;
  }

  private ensureCancelListener(): void {
    if (this.cancelSubscribed || this.hooks.subscribeContinuousCancel === undefined) {
      return;
    }
    this.cancelSubscribed = true;
    this.hooks.subscribeContinuousCancel((): void => {
      hilog.warn(DOMAIN, TAG, 'OS cancelled continuous background task; clearing active state');
      this.continuousActive = false;
      if (this.suspendDelayId < 0) {
        this.mode = 'idle';
      }
    });
  }

  static forAbility(ctx: common.UIAbilityContext): BackgroundKeepAlive {
    return new BackgroundKeepAlive(new SystemKeepAliveHooks(ctx));
  }

  isActive(): boolean {
    return this.active;
  }

  getMode(): KeepAliveMode {
    return this.mode;
  }

  getLastError(): string {
    return this.lastError;
  }

  getSuspendDelayId(): number {
    return this.suspendDelayId;
  }

  start(reason: string = 'yunkai-agent-loop'): Promise<KeepAliveMode> {
    this.lastReason = reason;
    const myEpoch: number = this.epoch + 1;
    this.epoch = myEpoch;
    this.active = true;
    this.ensureCancelListener();
    return this.runSerialized<KeepAliveMode>(async (): Promise<KeepAliveMode> => {
      if (myEpoch !== this.epoch || !this.active) {
        return this.mode;
      }
      if (this.continuousActive) {
        return 'continuous';
      }
      this.lastError = '';
      try {
        await this.hooks.startContinuous();
        if (myEpoch !== this.epoch || !this.active) {
          hilog.info(DOMAIN, TAG, 'startContinuous completed after stop/restart; cleaning up');
          try {
            await this.hooks.stopContinuous();
          } catch (stopErr) {
            hilog.warn(DOMAIN, TAG, 'cleanup stopContinuous failed: %{public}s', formatError(stopErr as Object));
          }
          return this.mode;
        }
        this.continuousActive = true;
        this.mode = 'continuous';
        this.clearSuspendDelay();
        hilog.info(DOMAIN, TAG, 'started continuous background task (DATA_TRANSFER) reason=%{public}s', reason);
        return 'continuous';
      } catch (e) {
        const detail: string = formatError(e as Object);
        this.lastError = detail;
        hilog.warn(DOMAIN, TAG, 'startContinuous failed (%{public}s); falling back to suspendDelay', detail);
        if (myEpoch !== this.epoch || !this.active) {
          return this.mode;
        }
        this.armSuspendDelay(reason);
        return this.mode;
      }
    });
  }

  refreshOnForeground(): Promise<KeepAliveMode> {
    if (!this.active) {
      return Promise.resolve('idle');
    }
    hilog.info(
      DOMAIN,
      TAG,
      'refreshOnForeground mode=%{public}s continuous=%{public}s suspendId=%{public}d',
      this.mode,
      String(this.continuousActive),
      this.suspendDelayId
    );
    if (this.continuousActive) {
      return Promise.resolve('continuous');
    }
    return this.start(this.lastReason);
  }

  stop(): Promise<void> {
    this.epoch += 1;
    this.active = false;
    this.clearSuspendDelay();
    this.mode = 'idle';
    return this.runSerialized<void>(async (): Promise<void> => {
      if (this.active) {
        return;
      }
      const shouldStopContinuous: boolean = this.continuousActive;
      this.continuousActive = false;
      this.mode = 'idle';
      if (!shouldStopContinuous) {
        return;
      }
      try {
        await this.hooks.stopContinuous();
        hilog.info(DOMAIN, TAG, 'stopped continuous background task');
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'stopContinuous failed: %{public}s', formatError(e as Object));
      }
    });
  }

  private armSuspendDelay(reason: string): boolean {
    this.clearSuspendDelay();
    try {
      let assignedId: number = -1;
      const id: number = this.hooks.requestSuspendDelay(reason, (): void => {
        if (assignedId >= 0 && this.suspendDelayId !== assignedId) {
          hilog.info(DOMAIN, TAG, 'ignoring stale suspendDelay expiry id=%{public}d activeId=%{public}d',
            assignedId, this.suspendDelayId);
          return;
        }
        hilog.warn(DOMAIN, TAG, 'suspendDelay expiring id=%{public}d', this.suspendDelayId);
        this.suspendDelayId = -1;
        if (!this.continuousActive) {
          this.mode = 'idle';
        }
      });
      assignedId = id;
      if (id >= 0) {
        this.suspendDelayId = id;
        if (!this.continuousActive) {
          this.mode = 'suspend_delay';
        }
        hilog.info(DOMAIN, TAG, 'started suspendDelay fallback id=%{public}d reason=%{public}s', id, reason);
        return true;
      }
      hilog.warn(DOMAIN, TAG, 'requestSuspendDelay returned invalid id=%{public}d', id);
      if (!this.continuousActive) {
        this.mode = 'idle';
      }
      return false;
    } catch (e) {
      const detail: string = formatError(e as Object);
      if (this.lastError === '') {
        this.lastError = detail;
      } else {
        this.lastError = `${this.lastError}; suspend=${detail}`;
      }
      hilog.warn(DOMAIN, TAG, 'requestSuspendDelay failed: %{public}s', detail);
      this.suspendDelayId = -1;
      if (!this.continuousActive) {
        this.mode = 'idle';
      }
      return false;
    }
  }

  private clearSuspendDelay(): void {
    if (this.suspendDelayId < 0) {
      return;
    }
    const id: number = this.suspendDelayId;
    this.suspendDelayId = -1;
    try {
      this.hooks.cancelSuspendDelay(id);
      hilog.info(DOMAIN, TAG, 'cancelled suspendDelay id=%{public}d', id);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'cancelSuspendDelay failed id=%{public}d err=%{public}s', id, formatError(e as Object));
    }
  }
}
