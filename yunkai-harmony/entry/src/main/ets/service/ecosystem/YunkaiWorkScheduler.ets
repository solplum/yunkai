import { workScheduler, WorkSchedulerExtensionAbility } from '@kit.BackgroundTasksKit';
import { TaskOperationRepo } from '../../store/TaskOperationRepo';
import { ScreenNotify } from '../screen/ScreenNotify';

export default class YunkaiWorkScheduler extends WorkSchedulerExtensionAbility {
  private lastWorkId: number = -1;
  private readonly activeWorks: Set<number> = new Set<number>();

  onWorkStart(work: workScheduler.WorkInfo): void {
    this.lastWorkId = work.workId;
    this.activeWorks.add(work.workId);
    void this.runRecoveryAudit(work.workId);
  }

  onWorkStop(work: workScheduler.WorkInfo): void {
    this.activeWorks.delete(work.workId);
  }

  isWorkActive(workId: number): boolean {
    return this.activeWorks.has(workId);
  }

  private async runRecoveryAudit(workId: number): Promise<void> {
    try {
      // Read-only audit: never call ensureRecovered() from :workScheduler so live main-process ops are untouched.
      const locked = await TaskOperationRepo.listUnknown(this.context);
      if (!this.activeWorks.has(workId)) {
        return;
      }
      if (locked.length > 0) {
        await ScreenNotify.notifyTakeover(`后台巡检发现 ${locked.length} 条未确认操作，请在设置中核销`);
      }
    } catch (_e) {
      // Ignore background query failure to keep WorkSchedulerExtensionAbility clean.
    } finally {
      this.activeWorks.delete(workId);
    }
  }

  getLastWorkId(): number {
    return this.lastWorkId;
  }
}

export { YunkaiWorkScheduler };
