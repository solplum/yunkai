import { reminderAgentManager, workScheduler } from '@kit.BackgroundTasksKit';
import { PrivacyGate } from '../../memory/PrivacyGate';

export interface WorkSchedulerAdapter {
  startWork(work: workScheduler.WorkInfo): void;
  stopWork(work: workScheduler.WorkInfo, needCancel: boolean): void;
  obtainAllWorks(): Promise<Array<workScheduler.WorkInfo>>;
}

export interface ReminderAdapter {
  publishReminder(req: reminderAgentManager.ReminderRequestTimer): Promise<number>;
  cancelReminder(reminderId: number): Promise<void>;
  getValidReminders(): Promise<Array<reminderAgentManager.ReminderRequest>>;
}

class SystemWorkSchedulerAdapter implements WorkSchedulerAdapter {
  startWork(work: workScheduler.WorkInfo): void {
    workScheduler.startWork(work);
  }

  stopWork(work: workScheduler.WorkInfo, needCancel: boolean): void {
    workScheduler.stopWork(work, needCancel);
  }

  async obtainAllWorks(): Promise<Array<workScheduler.WorkInfo>> {
    return await workScheduler.obtainAllWorks();
  }
}

class SystemReminderAdapter implements ReminderAdapter {
  async publishReminder(req: reminderAgentManager.ReminderRequestTimer): Promise<number> {
    return await reminderAgentManager.publishReminder(req);
  }

  async cancelReminder(reminderId: number): Promise<void> {
    await reminderAgentManager.cancelReminder(reminderId);
  }

  async getValidReminders(): Promise<Array<reminderAgentManager.ReminderRequest>> {
    return await reminderAgentManager.getValidReminders();
  }
}

export interface ScheduleOutcome {
  ok: boolean;
  id: number;
  detail: string;
}

export class BackgroundScheduleService {
  static readonly REMINDER_NOTIFICATION_ID: number = 4005;
  static readonly MIN_WORK_CYCLE_MS: number = 2 * 60 * 60 * 1000;
  static readonly DEFAULT_BUNDLE: string = 'com.zhuolin.yunkai';
  static readonly WORK_ABILITY: string = 'YunkaiWorkScheduler';

  private readonly workAdapter: WorkSchedulerAdapter;
  private readonly reminderAdapter: ReminderAdapter;

  constructor(
    workAdapter: WorkSchedulerAdapter = new SystemWorkSchedulerAdapter(),
    reminderAdapter: ReminderAdapter = new SystemReminderAdapter()
  ) {
    this.workAdapter = workAdapter;
    this.reminderAdapter = reminderAdapter;
  }

  static buildMaintenanceWorkInfo(
    workId: number,
    repeatCycleMs: number = BackgroundScheduleService.MIN_WORK_CYCLE_MS,
    bundleName: string = BackgroundScheduleService.DEFAULT_BUNDLE,
    abilityName: string = BackgroundScheduleService.WORK_ABILITY
  ): workScheduler.WorkInfo {
    const cleanCycle = Number.isFinite(repeatCycleMs) ? Math.floor(repeatCycleMs) : 0;
    const safeCycle = cleanCycle >= BackgroundScheduleService.MIN_WORK_CYCLE_MS
      ? cleanCycle
      : BackgroundScheduleService.MIN_WORK_CYCLE_MS;
    return {
      workId: workId,
      bundleName: bundleName,
      abilityName: abilityName,
      isPersisted: true,
      isRepeat: true,
      networkType: workScheduler.NetworkType.NETWORK_TYPE_ANY,
      repeatCycleTime: safeCycle
    };
  }

  scheduleMaintenanceWork(
    workId: number,
    repeatCycleMs: number = BackgroundScheduleService.MIN_WORK_CYCLE_MS,
    bundleName: string = BackgroundScheduleService.DEFAULT_BUNDLE,
    abilityName: string = BackgroundScheduleService.WORK_ABILITY
  ): ScheduleOutcome {
    if (!Number.isInteger(workId) || workId <= 0) {
      return { ok: false, id: -1, detail: 'invalid_work_id' };
    }
    if (!Number.isFinite(repeatCycleMs) || !Number.isInteger(repeatCycleMs) || repeatCycleMs < 0) {
      return { ok: false, id: -1, detail: 'invalid_repeat_cycle' };
    }
    const info = BackgroundScheduleService.buildMaintenanceWorkInfo(workId, repeatCycleMs, bundleName, abilityName);
    try {
      this.workAdapter.startWork(info);
      return { ok: true, id: workId, detail: 'work_scheduled' };
    } catch (e) {
      return { ok: false, id: -1, detail: (e as Error).message };
    }
  }

  cancelMaintenanceWork(
    workId: number,
    bundleName: string = BackgroundScheduleService.DEFAULT_BUNDLE,
    abilityName: string = BackgroundScheduleService.WORK_ABILITY
  ): ScheduleOutcome {
    if (!Number.isInteger(workId) || workId <= 0) {
      return { ok: false, id: -1, detail: 'invalid_work_id' };
    }
    const info = BackgroundScheduleService.buildMaintenanceWorkInfo(workId, BackgroundScheduleService.MIN_WORK_CYCLE_MS, bundleName, abilityName);
    try {
      this.workAdapter.stopWork(info, true);
      return { ok: true, id: workId, detail: 'work_cancelled' };
    } catch (e) {
      return { ok: false, id: -1, detail: (e as Error).message };
    }
  }

  async listScheduledWorks(): Promise<Array<workScheduler.WorkInfo>> {
    try {
      return await this.workAdapter.obtainAllWorks();
    } catch (_e) {
      return [];
    }
  }

  async publishTimerReminder(title: string, content: string, triggerDelaySeconds: number): Promise<ScheduleOutcome> {
    const cleanDelay = Math.round(triggerDelaySeconds);
    if (!Number.isFinite(cleanDelay) || cleanDelay < 1) {
      return { ok: false, id: -1, detail: 'invalid_trigger_seconds' };
    }
    const safeTitle = PrivacyGate.redact(title, 'strict').trim().slice(0, 64);
    const safeContent = PrivacyGate.redact(content, 'strict').trim().slice(0, 160);
    const req: reminderAgentManager.ReminderRequestTimer = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
      triggerTimeInSeconds: cleanDelay,
      notificationId: BackgroundScheduleService.REMINDER_NOTIFICATION_ID,
      title: safeTitle !== '' ? safeTitle : '云开定时提醒',
      content: safeContent !== '' ? safeContent : '待处理任务提醒',
      tapDismissed: true
    };
    try {
      const reminderId = await this.reminderAdapter.publishReminder(req);
      return { ok: true, id: reminderId, detail: 'reminder_published' };
    } catch (e) {
      return { ok: false, id: -1, detail: (e as Error).message };
    }
  }

  async cancelReminder(reminderId: number): Promise<boolean> {
    if (!Number.isInteger(reminderId) || reminderId < 0) {
      return false;
    }
    try {
      await this.reminderAdapter.cancelReminder(reminderId);
      return true;
    } catch (_e) {
      return false;
    }
  }

  async listReminders(): Promise<Array<reminderAgentManager.ReminderRequest>> {
    try {
      return await this.reminderAdapter.getValidReminders();
    } catch (_e) {
      return [];
    }
  }
}
