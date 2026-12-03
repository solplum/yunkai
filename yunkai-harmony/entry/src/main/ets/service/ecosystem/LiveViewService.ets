import { liveViewManager } from '@kit.LiveViewKit';
import { PrivacyGate } from '../../memory/PrivacyGate';
import { ScreenNotify } from '../screen/ScreenNotify';

export interface LiveViewPublishResult {
  ok: boolean;
  mode: 'LIVE_VIEW' | 'NOTIFICATION_FALLBACK';
  sequence: number;
  detail: string;
}

export interface LiveViewAdapter {
  isEnabled(): Promise<boolean>;
  start(view: liveViewManager.LiveView): Promise<void>;
  update(view: liveViewManager.LiveView): Promise<void>;
  stop(view: liveViewManager.LiveView): Promise<void>;
}

class SystemLiveViewAdapter implements LiveViewAdapter {
  async isEnabled(): Promise<boolean> {
    try {
      return await liveViewManager.isLiveViewEnabled();
    } catch (_e) {
      return false;
    }
  }

  async start(view: liveViewManager.LiveView): Promise<void> {
    const res = await liveViewManager.startLiveView(view);
    if (res.resultCode !== 0) {
      throw new Error(`liveview_start_failed:${res.resultCode}:${res.message}`);
    }
  }

  async update(view: liveViewManager.LiveView): Promise<void> {
    const res = await liveViewManager.updateLiveView(view);
    if (res.resultCode !== 0) {
      throw new Error(`liveview_update_failed:${res.resultCode}:${res.message}`);
    }
  }

  async stop(view: liveViewManager.LiveView): Promise<void> {
    const res = await liveViewManager.stopLiveView(view);
    if (res.resultCode !== 0) {
      throw new Error(`liveview_stop_failed:${res.resultCode}:${res.message}`);
    }
  }
}

type LiveViewLifecycle = 'IDLE' | 'ACTIVE' | 'FINISHED';

export class LiveViewService {
  static readonly DEFAULT_VIEW_ID: number = 5001;
  static readonly MAX_SEQUENCE_CAP: number = 2147483635;

  private readonly viewId: number;
  private readonly adapter: LiveViewAdapter;
  private sequenceNo: number = 0;
  private lifecycle: LiveViewLifecycle = 'IDLE';
  private liveViewOwned: boolean = false;
  private opQueue: Promise<void> = Promise.resolve();

  constructor(adapter: LiveViewAdapter = new SystemLiveViewAdapter(), viewId: number = LiveViewService.DEFAULT_VIEW_ID) {
    this.adapter = adapter;
    this.viewId = viewId;
  }

  private enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const next = this.opQueue.then(fn, fn);
    this.opQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  private async prepareNextSequence(title: string): Promise<number> {
    if (this.sequenceNo >= LiveViewService.MAX_SEQUENCE_CAP) {
      if (this.liveViewOwned) {
        const stopView = LiveViewService.buildLiveView(this.viewId, this.sequenceNo + 1, title, '重置实况窗口', false);
        try {
          await this.adapter.stop(stopView);
        } catch (_e) {
          // Ignore stop errors when resetting sequence cap.
        }
        this.liveViewOwned = false;
        this.lifecycle = 'FINISHED';
      }
      this.sequenceNo = 0;
    }
    this.sequenceNo += 1;
    return this.sequenceNo;
  }

  static buildLiveView(
    viewId: number,
    sequenceNo: number,
    rawTitle: string,
    rawSummary: string,
    isRunning: boolean
  ): liveViewManager.LiveView {
    const cleanTitle = PrivacyGate.redact(rawTitle, 'strict').trim().slice(0, 64);
    const cleanSummary = PrivacyGate.redact(rawSummary, 'strict').trim().slice(0, 128);
    const titleSafe = cleanTitle !== '' ? cleanTitle : '云开任务';
    const summarySafe = cleanSummary !== '' ? cleanSummary : (isRunning ? '执行中' : '已完成');

    const capsule: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: isRunning ? 1 : -1,
      title: titleSafe.slice(0, 24),
      content: summarySafe.slice(0, 32)
    };
    const contentLine: liveViewManager.RichText = {
      text: summarySafe
    };
    return {
      id: viewId,
      event: 'PROGRESS',
      sequence: sequenceNo,
      isMute: true,
      liveViewData: {
        primary: {
          title: titleSafe,
          content: [contentLine],
          keepTime: isRunning ? 0 : 60
        },
        capsule: capsule
      }
    };
  }

  async startProgress(title: string, summary: string): Promise<LiveViewPublishResult> {
    return await this.enqueue<LiveViewPublishResult>(async (): Promise<LiveViewPublishResult> => {
      const seq = await this.prepareNextSequence(title);
      const view = LiveViewService.buildLiveView(this.viewId, seq, title, summary, true);
      if (await this.adapter.isEnabled()) {
        try {
          await this.adapter.start(view);
          this.liveViewOwned = true;
          this.lifecycle = 'ACTIVE';
          return { ok: true, mode: 'LIVE_VIEW', sequence: seq, detail: 'live_view_started' };
        } catch (e) {
          this.liveViewOwned = false;
          this.lifecycle = 'IDLE';
          const fallbackOk = await ScreenNotify.notifyProgressChecked(`${view.liveViewData.primary.title}: ${summary}`);
          return { ok: fallbackOk, mode: 'NOTIFICATION_FALLBACK', sequence: seq, detail: `live_view_start_err:${(e as Error).message}` };
        }
      }
      this.liveViewOwned = false;
      this.lifecycle = 'IDLE';
      const fallbackOk = await ScreenNotify.notifyProgressChecked(`${view.liveViewData.primary.title}: ${summary}`);
      return { ok: fallbackOk, mode: 'NOTIFICATION_FALLBACK', sequence: seq, detail: 'live_view_disabled_or_unsupported' };
    });
  }

  async updateProgress(title: string, summary: string): Promise<LiveViewPublishResult> {
    return await this.enqueue<LiveViewPublishResult>(async (): Promise<LiveViewPublishResult> => {
      const seq = await this.prepareNextSequence(title);
      const view = LiveViewService.buildLiveView(this.viewId, seq, title, summary, true);
      if (this.liveViewOwned && this.lifecycle === 'ACTIVE' && (await this.adapter.isEnabled())) {
        try {
          await this.adapter.update(view);
          return { ok: true, mode: 'LIVE_VIEW', sequence: seq, detail: 'live_view_updated' };
        } catch (e) {
          // Keep liveViewOwned = true so finishProgress still stops the active view cleanly.
          const fallbackOk = await ScreenNotify.notifyProgressChecked(`${view.liveViewData.primary.title}: ${summary}`);
          return { ok: fallbackOk, mode: 'NOTIFICATION_FALLBACK', sequence: seq, detail: `live_view_update_err:${(e as Error).message}` };
        }
      }
      const fallbackOk = await ScreenNotify.notifyProgressChecked(`${view.liveViewData.primary.title}: ${summary}`);
      return { ok: fallbackOk, mode: 'NOTIFICATION_FALLBACK', sequence: seq, detail: 'live_view_inactive' };
    });
  }

  async finishProgress(title: string, summary: string): Promise<LiveViewPublishResult> {
    return await this.enqueue<LiveViewPublishResult>(async (): Promise<LiveViewPublishResult> => {
      const seq = await this.prepareNextSequence(title);
      const view = LiveViewService.buildLiveView(this.viewId, seq, title, summary, false);
      if (this.liveViewOwned) {
        try {
          await this.adapter.stop(view);
          this.liveViewOwned = false;
          this.lifecycle = 'FINISHED';
          await ScreenNotify.clearProgress();
          return { ok: true, mode: 'LIVE_VIEW', sequence: seq, detail: 'live_view_stopped' };
        } catch (e) {
          this.liveViewOwned = false;
          this.lifecycle = 'FINISHED';
          await ScreenNotify.clearProgress();
          const fallbackOk = await ScreenNotify.notifyResultChecked(summary);
          return { ok: fallbackOk, mode: 'NOTIFICATION_FALLBACK', sequence: seq, detail: `live_view_stop_err:${(e as Error).message}` };
        }
      }
      this.liveViewOwned = false;
      this.lifecycle = 'FINISHED';
      await ScreenNotify.clearProgress();
      const fallbackOk = await ScreenNotify.notifyResultChecked(summary);
      return { ok: fallbackOk, mode: 'NOTIFICATION_FALLBACK', sequence: seq, detail: 'live_view_fallback_completed' };
    });
  }
}
