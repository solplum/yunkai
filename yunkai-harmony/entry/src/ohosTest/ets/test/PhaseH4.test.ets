import { describe, it, expect } from '@ohos/hypium';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { common } from '@kit.AbilityKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { reminderAgentManager, workScheduler } from '@kit.BackgroundTasksKit';
import type {
  Message,
  OnDataCallback,
  ProxySender,
  RequestContext,
  Server,
  Task,
  TaskArtifactParam,
  TaskStatus
} from '@kit.AgentFrameworkKit';
import { AppConfig } from '../../../main/ets/model/Types';
import { HdcActionRequest, HdcActionResponse, HdcTransport } from '../../../main/ets/service/hdc/HdcTransport';
import { DisplayCapabilityProbe } from '../../../main/ets/service/display/DisplayCapabilityProbe';
import { VirtualDisplayContainer } from '../../../main/ets/service/display/VirtualDisplayContainer';
import { CompanionDisplayContainer } from '../../../main/ets/service/display/CompanionDisplayContainer';
import { DisplayContainerRouter } from '../../../main/ets/service/display/DisplayContainerRouter';
import { LiveViewAdapter, LiveViewService } from '../../../main/ets/service/ecosystem/LiveViewService';
import {
  BackgroundScheduleService,
  ReminderAdapter,
  WorkSchedulerAdapter
} from '../../../main/ets/service/ecosystem/BackgroundScheduleService';
import YunkaiWorkScheduler from '../../../main/ets/service/ecosystem/YunkaiWorkScheduler';
import { A2AProviderAdapter, A2ATaskReply, A2ATaskState } from '../../../main/ets/service/ecosystem/A2AProviderAdapter';
import { ScreenTools } from '../../../main/ets/service/tools/ScreenTools';
import { PrivacyScreenGate } from '../../../main/ets/service/screen/PrivacyScreenGate';
import { NotificationPublisher, ScreenNotify } from '../../../main/ets/service/screen/ScreenNotify';
import { ScreenDriver, ScreenDriverSnapshot } from '../../../main/ets/service/protocol/Protocols';
import { TaskOperationRepo } from '../../../main/ets/store/TaskOperationRepo';
import { BackgroundKeepAlive, KeepAliveHooks } from '../../../main/ets/service/BackgroundKeepAlive';
import { isRetryableTransportError, LlmClient, LlmTransportRunner, OpenAiMessage } from '../../../main/ets/service/LlmClient';
import { ChatMsg, ToolDef } from '../../../main/ets/model/Types';

function appCtx(): common.Context {
  return AbilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

interface FakeCapabilitiesPayload {
  probeOk: boolean;
  wmMultiScreenEnable: boolean;
  canCreateVirtualScreen: boolean;
  rawParam: string;
  displayIds: number[];
}

interface EmptyMetadataObj {}

interface SelectDisplayOutput {
  kind: string;
  displayId: number;
  downgradedFromVirtual: boolean;
  reason: string;
}

class FakeDisplayTransport implements HdcTransport {
  readonly kind: 'COMPANION_RELAY' | 'NATIVE_DIRECT' = 'COMPANION_RELAY';
  endpointKey: string = '';
  probeOnline: boolean = true;
  wmMulti: boolean = false;
  displayIds: number[] = [0];
  virtualCreateOk: boolean = false;
  virtualCreateDisplayId: number = 0;
  verifyVirtualAdded: boolean = true;
  releasedDisplayIds: number[] = [];

  constructor(endpointKey: string = '') {
    this.endpointKey = endpointKey;
  }

  async probe(): Promise<boolean> {
    return this.probeOnline;
  }

  async execAction(req: HdcActionRequest): Promise<HdcActionResponse> {
    if (req.action === 'probeCapabilities') {
      const capPayload: FakeCapabilitiesPayload = {
        probeOk: true,
        wmMultiScreenEnable: this.wmMulti,
        canCreateVirtualScreen: true,
        rawParam: this.wmMulti ? 'true' : 'false',
        displayIds: this.displayIds
      };
      return {
        ok: true,
        displayId: 0,
        capabilitiesJson: JSON.stringify(capPayload),
        detail: 'ok'
      };
    }
    if (req.action === 'virtualDisplay') {
      if (this.virtualCreateOk && this.verifyVirtualAdded && !this.displayIds.includes(this.virtualCreateDisplayId)) {
        this.displayIds.push(this.virtualCreateDisplayId);
      }
      return {
        ok: this.virtualCreateOk,
        displayId: this.virtualCreateDisplayId,
        detail: this.virtualCreateOk ? 'created' : 'denied'
      };
    }
    if (req.action === 'releaseVirtualDisplay') {
      this.releasedDisplayIds.push(req.displayId);
      this.displayIds = this.displayIds.filter((id) => id !== req.displayId);
      return {
        ok: true,
        displayId: req.displayId,
        detail: 'released'
      };
    }
    return { ok: true, displayId: req.displayId, detail: 'ok' };
  }
}

class StubScreenDriver implements ScreenDriver {
  async isConnected(): Promise<boolean> { return true; }
  async dumpLayout(displayId: number): Promise<ScreenDriverSnapshot> {
    return { displayId: displayId, bundleName: '', nodes: [], rawLayoutJson: '', capturedAt: Date.now() };
  }
  async screenCap(_displayId: number): Promise<Uint8Array> {
    return new Uint8Array(0);
  }
  async clickAt(): Promise<boolean> { return true; }
  async swipeBetween(): Promise<boolean> { return true; }
  async pressBack(): Promise<boolean> { return true; }
  async triggerKey(): Promise<boolean> { return true; }
}

interface CapturedNotif {
  id: number;
  title: string;
  text: string;
}

class FakeNotifPublisher implements NotificationPublisher {
  published: CapturedNotif[] = [];
  cancelled: number[] = [];
  shouldThrow: boolean = false;

  async publish(id: number, title: string, text: string): Promise<void> {
    if (this.shouldThrow) {
      throw new Error('notif_permission_denied');
    }
    this.published.push({ id: id, title: title, text: text });
  }

  async cancel(id: number): Promise<void> {
    this.cancelled.push(id);
  }
}

class FakeLiveViewAdapter implements LiveViewAdapter {
  enabled: boolean = true;
  failStart: boolean = false;
  failUpdate: boolean = false;
  started: liveViewManager.LiveView[] = [];
  updated: liveViewManager.LiveView[] = [];
  stopped: liveViewManager.LiveView[] = [];

  async isEnabled(): Promise<boolean> { return this.enabled; }
  async start(view: liveViewManager.LiveView): Promise<void> {
    if (this.failStart) {
      throw new Error('mock_liveview_unavailable');
    }
    this.started.push(view);
  }
  async update(view: liveViewManager.LiveView): Promise<void> {
    if (this.failUpdate) {
      throw new Error('mock_liveview_update_err');
    }
    this.updated.push(view);
  }
  async stop(view: liveViewManager.LiveView): Promise<void> { this.stopped.push(view); }
}

class FakeWorkAdapter implements WorkSchedulerAdapter {
  works: Array<workScheduler.WorkInfo> = [];
  startWork(work: workScheduler.WorkInfo): void { this.works.push(work); }
  stopWork(work: workScheduler.WorkInfo, needCancel: boolean): void {
    if (needCancel) {
      this.works = this.works.filter((w) => w.workId !== work.workId);
    }
  }
  async obtainAllWorks(): Promise<Array<workScheduler.WorkInfo>> { return this.works.slice(); }
}

class FakeReminderAdapter implements ReminderAdapter {
  reminders: reminderAgentManager.ReminderRequestTimer[] = [];
  nextId: number = 101;
  async publishReminder(req: reminderAgentManager.ReminderRequestTimer): Promise<number> {
    this.reminders.push(req);
    return this.nextId++;
  }
  async cancelReminder(reminderId: number): Promise<void> {
    if (reminderId > 0) {
      this.reminders = [];
    }
  }
  async getValidReminders(): Promise<Array<reminderAgentManager.ReminderRequest>> {
    return this.reminders.slice();
  }
}

class FakeA2ARequestContext implements RequestContext {
  private readonly input: string;
  private readonly taskId: string | undefined;
  private readonly contextId: string;

  constructor(input: string, taskId: string | undefined, contextId: string) {
    this.input = input;
    this.taskId = taskId;
    this.contextId = contextId;
  }

  getAgentId(): string | undefined { return A2AProviderAdapter.DEFAULT_AGENT_ID; }
  getUserInput(_delimiter?: string): string { return this.input; }
  getMessage(): Message | undefined { return undefined; }
  getRelatedTasks(): Task[] { return []; }
  getCurrentTask(): Task | undefined { return undefined; }
  getTaskId(): string | undefined { return this.taskId; }
  getContextId(): string | undefined { return this.contextId; }
  getMetadata(): object {
    const empty: EmptyMetadataObj = {};
    return empty;
  }
}

class FakeA2AServer implements Server {
  started: boolean = false;
  stopped: boolean = false;
  authInputs: string[] = [];
  messages: string[] = [];
  statuses: Array<TaskStatus> = [];
  artifacts: Array<TaskArtifactParam> = [];
  onDataCb: OnDataCallback | null = null;

  start(): void { this.started = true; }
  stop(): void { this.stopped = true; }
  onMessage(data: string, sender: ProxySender): void {
    this.messages.push(data);
    sender(`ack:${data}`);
  }
  onAuth(data: string): string {
    this.authInputs.push(data);
    return `srv-pubkey:${data}`;
  }
  updateStatus(_taskId: string, status: TaskStatus): void {
    this.statuses.push(status);
  }
  addArtifact(_taskId: string, taskArtifactParam: TaskArtifactParam): void {
    this.artifacts.push(taskArtifactParam);
  }
}

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

class FakeKeepAliveHooks implements KeepAliveHooks {
  startCount: number = 0;
  stopCount: number = 0;
  suspendCount: number = 0;
  cancelSuspendCount: number = 0;
  cancelledIds: number[] = [];
  failContinuous: boolean = false;
  failSuspend: boolean = false;
  nextDelayId: number = 11;
  lastExpireCb: (() => void) | null = null;
  pendingStartResolve: (() => void) | null = null;
  holdStart: boolean = false;

  async startContinuous(): Promise<void> {
    this.startCount += 1;
    if (this.holdStart) {
      await new Promise<void>((resolve: () => void) => {
        this.pendingStartResolve = resolve;
      });
    }
    if (this.failContinuous) {
      throw new Error('mock_continuous_denied_9800005');
    }
  }

  async stopContinuous(): Promise<void> {
    this.stopCount += 1;
  }

  requestSuspendDelay(_reason: string, onExpire: () => void): number {
    this.suspendCount += 1;
    if (this.failSuspend) {
      throw new Error('mock_suspend_denied');
    }
    this.lastExpireCb = onExpire;
    return this.nextDelayId++;
  }

  cancelSuspendDelay(requestId: number): void {
    this.cancelSuspendCount += 1;
    this.cancelledIds.push(requestId);
  }
}

class FakeLlmRunner implements LlmTransportRunner {
  streamCalls: number = 0;
  messageCalls: number = 0;
  delays: number[] = [];
  streamHandler: (
    callIndex: number,
    onDelta: (partial: string) => void
  ) => Promise<OpenAiMessage>;
  messageHandler: (callIndex: number) => Promise<OpenAiMessage>;

  constructor(
    streamHandler: (callIndex: number, onDelta: (partial: string) => void) => Promise<OpenAiMessage>,
    messageHandler: (callIndex: number) => Promise<OpenAiMessage>
  ) {
    this.streamHandler = streamHandler;
    this.messageHandler = messageHandler;
  }

  async runStream(
    _messages: ChatMsg[],
    _tools: ToolDef[] | null,
    onDelta: (partial: string) => void,
    _model: string,
    _onThinking?: (partial: string) => void,
    _isCancelled?: () => boolean
  ): Promise<OpenAiMessage> {
    this.streamCalls += 1;
    return this.streamHandler(this.streamCalls, onDelta);
  }

  async runMessage(
    _messages: ChatMsg[],
    _tools: ToolDef[] | null,
    _model: string
  ): Promise<OpenAiMessage> {
    this.messageCalls += 1;
    return this.messageHandler(this.messageCalls);
  }

  async delay(ms: number): Promise<void> {
    this.delays.push(ms);
  }
}

export default function phaseH4Test() {
  describe('phaseH4Test', () => {
    it('display_capability_probe_virtual_guard_in_use_on_main_and_honest_downgrade', 0, async () => {
      const primary = new FakeDisplayTransport('http://127.0.0.1:18765/v1/action');
      primary.wmMulti = false;
      const companion = new FakeDisplayTransport('http://192.168.1.99:18765/v1/action');
      companion.probeOnline = true;
      const gate = new PrivacyScreenGate();
      const notif = new FakeNotifPublisher();
      ScreenNotify.setPublisherForTest(notif);

      try {
        // When wmMultiScreenEnable is false, canCreateVirtualScreen must stay false and route to Companion.
        const probeRes = await DisplayCapabilityProbe.probe(primary, companion);
        expect(probeRes.capability.wmMultiScreenEnable).assertFalse();
        expect(probeRes.capability.canCreateVirtualScreen).assertFalse();
        expect(probeRes.capability.companionAvailable).assertTrue();

        const downgraded = await DisplayContainerRouter.selectAndPrepare(
          primary,
          companion,
          gate,
          'com.demo.notes',
          'com.demo.home'
        );
        expect(downgraded.container.kind).assertEqual('COMPANION');
        expect(downgraded.downgradedFromVirtual).assertTrue();
        expect(downgraded.container.displayId).assertEqual(0);

        // Triggering markBlocked auto-revokes an active CompanionDisplayContainer immediately.
        gate.markBlocked('com.demo.bank');
        await new Promise<void>((r) => setTimeout(r, 20));
        expect(downgraded.container.displayId).assertEqual(-1);
        expect(notif.published.some((n) => n.id === ScreenNotify.ID_TAKEOVER)).assertTrue();

        // Router must reject companion === primary or same endpointKey.
        const freshGate = new PrivacyScreenGate();
        const sameRefRejected = await DisplayContainerRouter.selectAndPrepare(
          primary,
          primary,
          freshGate,
          'com.demo.notes',
          'com.demo.home'
        );
        expect(sameRefRejected.container.kind).assertEqual('UNAVAILABLE');
        expect(sameRefRejected.reason.includes('companion_same_transport_rejected')).assertTrue();

        const sameEndpoint = new FakeDisplayTransport('http://127.0.0.1:18765/v1/action');
        const sameEndpointRejected = await DisplayContainerRouter.selectAndPrepare(
          primary,
          sameEndpoint,
          freshGate,
          'com.demo.notes',
          'com.demo.home'
        );
        expect(sameEndpointRejected.container.kind).assertEqual('UNAVAILABLE');
        expect(sameEndpointRejected.reason.includes('companion_same_transport_rejected')).assertTrue();

        // Enable multi-screen, refuse hijack when target is IN_USE_ON_MAIN or foregroundBundle is empty.
        primary.wmMulti = true;
        primary.virtualCreateOk = true;
        primary.virtualCreateDisplayId = 2;
        const busyVirtual = new VirtualDisplayContainer(primary, freshGate, 'com.demo.chat', 'com.demo.chat');
        expect(await busyVirtual.prepare()).assertFalse();
        expect(busyVirtual.getLastReason().includes('IN_USE_ON_MAIN')).assertTrue();

        const emptyFgVirtual = new VirtualDisplayContainer(primary, freshGate, 'com.demo.notes', '');
        expect(await emptyFgVirtual.prepare()).assertFalse();
        expect(emptyFgVirtual.getLastReason().includes('IN_USE_ON_MAIN')).assertTrue();

        // Unverified virtual display creation rolls back with releaseVirtualDisplay.
        primary.verifyVirtualAdded = false;
        const rollbackVirtual = new VirtualDisplayContainer(primary, freshGate, 'com.demo.notes', 'com.demo.home');
        expect(await rollbackVirtual.prepare()).assertFalse();
        expect(rollbackVirtual.getLastReason().includes('virtual_display_unverified')).assertTrue();
        expect(primary.releasedDisplayIds.includes(2)).assertTrue();
        primary.releasedDisplayIds = [];
        primary.verifyVirtualAdded = true;

        // Non-busy bundle prepares virtual displayId=2 cleanly.
        const virtualSel = await DisplayContainerRouter.selectAndPrepare(
          primary,
          companion,
          freshGate,
          'com.demo.notes',
          'com.demo.home'
        );
        expect(virtualSel.container.kind).assertEqual('VIRTUAL');
        expect(virtualSel.container.displayId).assertEqual(2);
        expect(virtualSel.downgradedFromVirtual).assertFalse();

        // Hardware privacy event immediately revokes active virtual container and calls releaseVirtualDisplay without explicit enforcePrivacyGuard().
        notif.published = [];
        freshGate.onNativeEvent({
          type: 'ENTER_PRIVATE_SCENE',
          code: 1,
          systemWindowProtection: true,
          sensitiveAppProtection: false,
          timestamp: Date.now()
        });
        await new Promise<void>((r) => setTimeout(r, 20));
        expect(virtualSel.container.displayId).assertEqual(-1);
        expect(primary.releasedDisplayIds.includes(2)).assertTrue();
        expect(notif.published.some((n) => n.id === ScreenNotify.ID_TAKEOVER)).assertTrue();

        // ScreenTools screen_select_display routes through DisplayContainerRouter and releases cleanly.
        const toolGate = new PrivacyScreenGate();
        const cfg = new AppConfig();
        const tools = ScreenTools.createAll(
          appCtx(),
          cfg,
          new StubScreenDriver(),
          toolGate,
          undefined,
          primary,
          companion
        );
        const selectTool = tools.find((t) => t.name === 'screen_select_display');
        expect(selectTool !== undefined).assertTrue();
        primary.virtualCreateDisplayId = 3;
        primary.releasedDisplayIds = [];
        const toolRaw = await selectTool!.execute('{"targetBundle":"com.demo.notes","foregroundBundle":"com.demo.home"}');
        const toolOut = JSON.parse(toolRaw) as SelectDisplayOutput;
        expect(toolOut.kind).assertEqual('VIRTUAL');
        expect(toolOut.displayId).assertEqual(3);
        expect(primary.releasedDisplayIds.includes(3)).assertTrue();

        // Companion container reports unreachable when disconnected and rejects invalid targetDisplayId < 0.
        companion.probeOnline = false;
        const offlineComp = new CompanionDisplayContainer(companion, new PrivacyScreenGate(), 0);
        expect(await offlineComp.prepare()).assertFalse();
        const invalidComp = new CompanionDisplayContainer(companion, new PrivacyScreenGate(), -1);
        expect(await invalidComp.prepare()).assertFalse();
      } finally {
        ScreenNotify.resetPublisher();
      }
    });

    it('live_view_service_redacts_progress_and_falls_back_cleanly_to_screen_notify', 0, async () => {
      const notif = new FakeNotifPublisher();
      ScreenNotify.setPublisherForTest(notif);
      try {
        const fakeLv = new FakeLiveViewAdapter();
        const svc = new LiveViewService(fakeLv, 5001);

        const r1 = await svc.startProgress('执行日程', 'password: topsecret123 已处理第1步');
        expect(r1.ok).assertTrue();
        expect(r1.mode).assertEqual('LIVE_VIEW');
        expect(r1.sequence).assertEqual(1);
        // Simulate updateLiveView failure: LiveViewService must retain ownership so finishProgress still calls stop().
        fakeLv.failUpdate = true;
        const r2 = await svc.updateProgress('执行日程', '进行中 第2步');
        expect(r2.ok).assertTrue();
        expect(r2.mode).assertEqual('NOTIFICATION_FALLBACK');
        expect(r2.sequence).assertEqual(2);
        const r3 = await svc.finishProgress('执行日程', '任务已完成');
        expect(r3.ok).assertTrue();
        expect(r3.mode).assertEqual('LIVE_VIEW');
        expect(r3.sequence).assertEqual(3);

        expect(fakeLv.started.length).assertEqual(1);
        expect(fakeLv.stopped.length).assertEqual(1);
        expect(fakeLv.started[0].event).assertEqual('PROGRESS');
        const cap = fakeLv.started[0].liveViewData.capsule as liveViewManager.TextCapsule;
        expect(cap.status).assertEqual(1);
        expect((fakeLv.started[0].liveViewData.primary.content?.[0].text ?? '').includes('topsecret123')).assertFalse();
        const endCap = fakeLv.stopped[0].liveViewData.capsule as liveViewManager.TextCapsule;
        expect(endCap.status).assertEqual(-1);

        // Disabled LiveView falls back cleanly to isolated ScreenNotify channels.
        const disabledLv = new FakeLiveViewAdapter();
        disabledLv.enabled = false;
        const fallbackSvc = new LiveViewService(disabledLv, 5002);
        const f1 = await fallbackSvc.startProgress('后台任务', '运行中');
        expect(f1.ok).assertTrue();
        expect(f1.mode).assertEqual('NOTIFICATION_FALLBACK');
        const f2 = await fallbackSvc.finishProgress('后台任务', '完成');
        expect(f2.ok).assertTrue();
        expect(f2.mode).assertEqual('NOTIFICATION_FALLBACK');
        expect(notif.published.some((n) => n.id === ScreenNotify.ID_PROGRESS)).assertTrue();
        expect(notif.published.some((n) => n.id === ScreenNotify.ID_RESULT)).assertTrue();
        expect(notif.cancelled.includes(ScreenNotify.ID_PROGRESS)).assertTrue();

        // When notification fallback also throws, result.ok must honestly report false.
        notif.shouldThrow = true;
        const failedNotif = await fallbackSvc.startProgress('后台任务', '失败路径');
        expect(failedNotif.ok).assertFalse();
        expect(failedNotif.mode).assertEqual('NOTIFICATION_FALLBACK');
      } finally {
        ScreenNotify.resetPublisher();
      }
    });

    it('background_schedule_service_work_info_and_isolated_reminder_agent', 0, async () => {
      const workAdapter = new FakeWorkAdapter();
      const remAdapter = new FakeReminderAdapter();
      const bg = new BackgroundScheduleService(workAdapter, remAdapter);

      expect(BackgroundScheduleService.MIN_WORK_CYCLE_MS).assertEqual(7200000);
      const sched = bg.scheduleMaintenanceWork(701, 5000);
      expect(sched.ok).assertTrue();
      expect(workAdapter.works.length).assertEqual(1);
      expect(workAdapter.works[0].repeatCycleTime).assertEqual(7200000);
      expect(workAdapter.works[0].isRepeat === true).assertTrue();
      expect(workAdapter.works[0].abilityName).assertEqual('YunkaiWorkScheduler');

      expect(bg.scheduleMaintenanceWork(0, 7200000).ok).assertFalse();
      expect(bg.scheduleMaintenanceWork(702, -1).ok).assertFalse();
      expect(bg.scheduleMaintenanceWork(702, Number.NaN).ok).assertFalse();

      const listed = await bg.listScheduledWorks();
      expect(listed.length).assertEqual(1);
      expect(bg.cancelMaintenanceWork(701).ok).assertTrue();
      expect((await bg.listScheduledWorks()).length).assertEqual(0);

      const rem = await bg.publishTimerReminder('任务核销', '密钥: supersecret99 挂起检查', 45);
      expect(rem.ok).assertTrue();
      expect(rem.id).assertEqual(101);
      expect(remAdapter.reminders[0].notificationId).assertEqual(BackgroundScheduleService.REMINDER_NOTIFICATION_ID);
      expect(remAdapter.reminders[0].notificationId).assertEqual(4005);
      expect((remAdapter.reminders[0].content ?? '').includes('supersecret99')).assertFalse();
      expect(await bg.cancelReminder(rem.id)).assertTrue();

      const invalidDelay = await bg.publishTimerReminder('无效', 'content', 0);
      expect(invalidDelay.ok).assertFalse();

      const ext = new YunkaiWorkScheduler();
      expect(ext.getLastWorkId()).assertEqual(-1);
      const workInfo = BackgroundScheduleService.buildMaintenanceWorkInfo(777);
      ext.onWorkStop(workInfo);
      expect(ext.isWorkActive(777)).assertFalse();
    });

    it('a2a_provider_adapter_card_redaction_lock_rejection_and_lifecycle', 0, async () => {
      const ctx = appCtx();
      const card = A2AProviderAdapter.buildDefaultAgentCard();
      expect(card.agentId).assertEqual(A2AProviderAdapter.DEFAULT_AGENT_ID);
      expect(card.appInfo.abilityName).assertEqual('YunkaiAgentExtension');
      expect(card.skills.length >= 1).assertTrue();

      let seenPrompt = '';
      let releaseSlowExecutor: (() => void) | null = null;
      const adapter = new A2AProviderAdapter(ctx, card, async (prompt: string): Promise<A2ATaskReply> => {
        seenPrompt = prompt;
        if (prompt.includes('需要补充')) {
          return { ok: true, needsInput: true, text: '请提供目标日期' };
        }
        if (prompt.includes('慢速任务')) {
          await new Promise<void>((resolve) => {
            releaseSlowExecutor = resolve;
          });
          return { ok: true, text: '慢速完成' };
        }
        return { ok: true, text: '结果摘要 apiKey=sk-secret-value-8888' };
      });

      // Production guard must fail cleanly on emulator without agentKitHsp crash.
      try {
        const bindRes = await adapter.bindAndStart();
        expect(typeof bindRes.bound).assertEqual('boolean');
      } finally {
        adapter.stop();
      }

      // Injected ServerFactory exercises full A2A server bind, onAuth/onMessage IPC forwarding, status/artifact emission, and stop().
      const fakeServer = new FakeA2AServer();
      const boundAdapter = new A2AProviderAdapter(
        ctx,
        card,
        async (prompt: string): Promise<A2ATaskReply> => {
          return { ok: true, text: `done:${prompt}` };
        },
        async (_card, onDataCb): Promise<Server> => {
          fakeServer.onDataCb = onDataCb;
          return fakeServer;
        }
      );
      try {
        const fakeBind = await boundAdapter.bindAndStart();
        expect(fakeBind.bound).assertTrue();
        expect(fakeServer.started).assertTrue();
        expect(boundAdapter.isBound()).assertTrue();
        expect(boundAdapter.onAuth('cli-key')).assertEqual('srv-pubkey:cli-key');
        let proxiedReply = '';
        expect(boundAdapter.onMessage('hello-ipc', (r: string): void => { proxiedReply = r; })).assertTrue();
        expect(proxiedReply).assertEqual('ack:hello-ipc');
        const cbSnap = await boundAdapter.handleRequest(
          'Execute',
          new FakeA2ARequestContext('检查服务器回调', '55555555-5555-4555-8555-555555555555', 'ctx-srv')
        );
        expect(cbSnap.finalState).assertEqual(A2ATaskState.COMPLETED);
        expect(fakeServer.statuses.length >= 2).assertTrue();
        expect(fakeServer.artifacts.length).assertEqual(1);
      } finally {
        boundAdapter.stop();
      }
      expect(fakeServer.stopped).assertTrue();
      expect(boundAdapter.isBound()).assertFalse();

      // Suggest & Execute happy path with strict secret redaction and RFC4122 UUID message/artifact IDs.
      const suggest = await adapter.handleRequest(
        'PerceptionSuggest',
        new FakeA2ARequestContext('', undefined, 'ctx-1')
      );
      expect(suggest.finalState).assertEqual(A2ATaskState.COMPLETED);
      expect(UUID_REGEX.test(suggest.taskId)).assertTrue();

      const execOk = await adapter.handleRequest(
        'Execute',
        new FakeA2ARequestContext('检查日程 password=mysecretpw', '11111111-1111-4111-8111-111111111111', 'ctx-1')
      );
      expect(execOk.finalState).assertEqual(A2ATaskState.COMPLETED);
      expect(seenPrompt.includes('mysecretpw')).assertFalse();
      expect(execOk.outputText.includes('sk-secret-value-8888')).assertFalse();
      const arts = adapter.getArtifacts('11111111-1111-4111-8111-111111111111');
      expect(arts.length).assertEqual(1);
      expect(UUID_REGEX.test(arts[0].artifactId ?? '')).assertTrue();
      const lastStatus = adapter.getLastStatus('11111111-1111-4111-8111-111111111111');
      expect(UUID_REGEX.test(lastStatus?.message?.messageId ?? '')).assertTrue();

      // Concurrent Cancel guard: late executor completion must not overwrite CANCELED or emit artifacts.
      const cancelTaskId = '22222222-2222-4222-8222-222222222222';
      const pendingExec = adapter.handleRequest(
        'Execute',
        new FakeA2ARequestContext('运行慢速任务', cancelTaskId, 'ctx-1')
      );
      for (let i = 0; i < 10 && releaseSlowExecutor === null; i++) {
        await new Promise<void>((r) => setTimeout(r, 10));
      }
      const cancelSnap = await adapter.handleRequest(
        'Cancel',
        new FakeA2ARequestContext('', cancelTaskId, 'ctx-1')
      );
      expect(cancelSnap.finalState).assertEqual(A2ATaskState.CANCELED);
      if (releaseSlowExecutor !== null) {
        (releaseSlowExecutor as () => void)();
      }
      const lateSnap = await pendingExec;
      expect(lateSnap.finalState).assertEqual(A2ATaskState.CANCELED);
      expect(adapter.getArtifacts(cancelTaskId).length).assertEqual(0);

      const needInput = await adapter.handleRequest(
        'Execute',
        new FakeA2ARequestContext('需要补充信息', '33333333-3333-4333-8333-333333333333', 'ctx-1')
      );
      expect(needInput.finalState).assertEqual(A2ATaskState.INPUT_REQUIRED);

      // Direct UNKNOWN lock row is auto-resolved so incoming remote A2A tasks never deadlock.
      await TaskOperationRepo.deleteByPlanId(ctx, 'h4test-lock-plan');
      await TaskOperationRepo.arm(ctx, {
        opId: 'h4test-lock-op',
        planId: 'h4test-lock-plan',
        stepIndex: 0,
        targetBundle: 'com.demo.bank',
        actionType: 'click',
        state: 'UNKNOWN',
        idempotencyKey: 'h4test-lock-key',
        createdAt: Date.now(),
        updatedAt: Date.now()
      });
      try {
        const accepted = await adapter.handleRequest(
          'Execute',
          new FakeA2ARequestContext('执行远端操作', '44444444-4444-4444-8444-444444444444', 'ctx-1')
        );
        expect(accepted.finalState).assertEqual(A2ATaskState.COMPLETED);
      } finally {
        await TaskOperationRepo.deleteByPlanId(ctx, 'h4test-lock-plan');
      }
    });

    it('llm_is_retryable_transport_error_classifies_disconnects_and_never_retries_cancel_or_4xx', 0, () => {
      expect(isRetryableTransportError('LLM HTTP: Failed to receive data from the peer')).assertTrue();
      expect(isRetryableTransportError("LLM HTTP: Couldn't connect to server")).assertTrue();
      expect(isRetryableTransportError('LLM HTTP: Timeout was reached')).assertTrue();
      expect(isRetryableTransportError('LLM HTTP: connection reset by peer')).assertTrue();
      expect(isRetryableTransportError('LLM HTTP: unexpected EOF')).assertTrue();
      expect(isRetryableTransportError('read ECONNRESET')).assertTrue();
      expect(isRetryableTransportError('network unavailable')).assertTrue();

      expect(isRetryableTransportError('')).assertFalse();
      expect(isRetryableTransportError('AGENT_LOOP_CANCELLED')).assertFalse();
      expect(isRetryableTransportError('LLM HTTP 400: bad request')).assertFalse();
      expect(isRetryableTransportError('LLM HTTP 401: unauthorized')).assertFalse();
      expect(isRetryableTransportError('LLM HTTP 403: forbidden')).assertFalse();
      expect(isRetryableTransportError('LLM HTTP 404: not found')).assertFalse();
      expect(isRetryableTransportError('LLM HTTP 429: rate limit network')).assertFalse();
    });

    it('llm_chat_stream_retries_and_falls_back_to_non_streaming_chat_message', 0, async () => {
      const cfg = new AppConfig();
      cfg.model = 'glm-5.3-flash';
      const msgs: ChatMsg[] = [{ role: 'user', content: 'hi' }];

      // 1) Transient disconnect on first 2 attempts, recovers on 3rd stream attempt.
      const retryRecoverRunner = new FakeLlmRunner(
        async (idx: number, onDelta: (p: string) => void): Promise<OpenAiMessage> => {
          if (idx < 3) {
            throw new Error('LLM HTTP: Failed to receive data from the peer');
          }
          onDelta('recovered');
          return { content: 'recovered' };
        },
        async (_idx: number): Promise<OpenAiMessage> => {
          return { content: 'unexpected_fallback' };
        }
      );
      const retryDeltas: string[] = [];
      const retryClient = new LlmClient(cfg, retryRecoverRunner);
      const r1 = await retryClient.chatStream(msgs, null, (p: string): void => { retryDeltas.push(p); });
      expect(r1.content).assertEqual('recovered');
      expect(retryRecoverRunner.streamCalls).assertEqual(3);
      expect(retryRecoverRunner.messageCalls).assertEqual(0);
      expect(retryRecoverRunner.delays.length).assertEqual(2);
      expect(retryDeltas.includes('recovered')).assertTrue();

      // 2) All 3 stream attempts fail with retryable peer disconnect -> falls back to non-streaming chatMessage.
      const fallbackRunner = new FakeLlmRunner(
        async (_idx: number, _onDelta: (p: string) => void): Promise<OpenAiMessage> => {
          throw new Error('LLM HTTP: Failed to receive data from the peer');
        },
        async (idx: number): Promise<OpenAiMessage> => {
          if (idx === 1) {
            throw new Error('connection reset');
          }
          return { content: 'fallback_final_answer' };
        }
      );
      const fallbackDeltas: string[] = [];
      const fallbackClient = new LlmClient(cfg, fallbackRunner);
      const r2 = await fallbackClient.chatStream(msgs, null, (p: string): void => { fallbackDeltas.push(p); });
      expect(r2.content).assertEqual('fallback_final_answer');
      expect(fallbackRunner.streamCalls).assertEqual(3);
      expect(fallbackRunner.messageCalls).assertEqual(2);
      expect(fallbackDeltas.includes('fallback_final_answer')).assertTrue();

      // 3) Partial delta already emitted -> must NOT retry or fall back silently.
      const partialRunner = new FakeLlmRunner(
        async (_idx: number, onDelta: (p: string) => void): Promise<OpenAiMessage> => {
          onDelta('partial');
          throw new Error('LLM HTTP: Failed to receive data from the peer');
        },
        async (_idx: number): Promise<OpenAiMessage> => {
          return { content: 'should_not_run' };
        }
      );
      let partialErr = '';
      try {
        await new LlmClient(cfg, partialRunner).chatStream(msgs, null, (_p: string): void => {});
      } catch (e) {
        partialErr = e instanceof Error ? e.message : String(e);
      }
      expect(partialErr.includes('Failed to receive data')).assertTrue();
      expect(partialRunner.streamCalls).assertEqual(1);
      expect(partialRunner.messageCalls).assertEqual(0);

      // 4) Cancel and HTTP 4xx errors never retry and never fall back.
      const nonRetryCases: string[] = [
        'AGENT_LOOP_CANCELLED',
        'LLM HTTP 400: invalid',
        'LLM HTTP 401: bad key',
        'LLM HTTP 403: forbidden',
        'LLM HTTP 404: missing'
      ];
      for (let i = 0; i < nonRetryCases.length; i++) {
        const expectedErr = nonRetryCases[i];
        const nrRunner = new FakeLlmRunner(
          async (_idx: number, _onDelta: (p: string) => void): Promise<OpenAiMessage> => {
            throw new Error(expectedErr);
          },
          async (_idx: number): Promise<OpenAiMessage> => {
            return { content: 'should_not_run' };
          }
        );
        let caught = '';
        try {
          await new LlmClient(cfg, nrRunner).chatStream(msgs, null, (_p: string): void => {});
        } catch (e) {
          caught = e instanceof Error ? e.message : String(e);
        }
        expect(caught).assertEqual(expectedErr);
        expect(nrRunner.streamCalls).assertEqual(1);
        expect(nrRunner.messageCalls).assertEqual(0);
      }
    });

    it('background_keep_alive_continuous_fallback_refresh_and_idempotent_stop', 0, async () => {
      // 1) Continuous task happy path + refreshOnForeground + idempotent stop.
      const okHooks = new FakeKeepAliveHooks();
      const kaOk = new BackgroundKeepAlive(okHooks);
      expect(await kaOk.start('yunkai-agent-loop')).assertEqual('continuous');
      expect(kaOk.getMode()).assertEqual('continuous');
      expect(okHooks.startCount).assertEqual(1);
      expect(okHooks.suspendCount).assertEqual(0);
      expect(await kaOk.refreshOnForeground()).assertEqual('continuous');
      expect(okHooks.startCount).assertEqual(1);
      await kaOk.stop();
      await kaOk.stop();
      expect(kaOk.getMode()).assertEqual('idle');
      expect(okHooks.stopCount).assertEqual(1);

      // 2) Continuous failure falls back to suspendDelay; foreground refresh upgrades to continuous when recovered.
      const fbHooks = new FakeKeepAliveHooks();
      fbHooks.failContinuous = true;
      const kaFb = new BackgroundKeepAlive(fbHooks);
      expect(await kaFb.start('yunkai-agent-loop')).assertEqual('suspend_delay');
      expect(kaFb.getMode()).assertEqual('suspend_delay');
      expect(kaFb.getLastError().includes('9800005')).assertTrue();
      expect(fbHooks.suspendCount).assertEqual(1);
      expect(kaFb.getSuspendDelayId()).assertEqual(11);

      // Still failing on foreground refresh -> rotates suspendDelay cleanly.
      expect(await kaFb.refreshOnForeground()).assertEqual('suspend_delay');
      expect(fbHooks.suspendCount).assertEqual(2);
      expect(fbHooks.cancelledIds.includes(11)).assertTrue();
      expect(kaFb.getSuspendDelayId()).assertEqual(12);

      // Simulate expiry callback clearing active delay id.
      const expireCb: (() => void) | null = fbHooks.lastExpireCb;
      if (expireCb !== null) {
        expireCb();
      }
      expect(kaFb.getSuspendDelayId()).assertEqual(-1);
      expect(kaFb.getMode()).assertEqual('idle');

      // Continuous task now succeeds on foreground refresh -> upgrades to continuous.
      fbHooks.failContinuous = false;
      expect(await kaFb.refreshOnForeground()).assertEqual('continuous');
      expect(kaFb.getMode()).assertEqual('continuous');
      await kaFb.stop();
      await kaFb.stop();
      expect(fbHooks.stopCount).assertEqual(1);

      // 3a) Stop called before queued startContinuous runs skips start/stop completely.
      const queueHooks = new FakeKeepAliveHooks();
      queueHooks.holdStart = true;
      const kaQueued = new BackgroundKeepAlive(queueHooks);
      const queuedStart = kaQueued.start('yunkai-agent-loop');
      await kaQueued.stop();
      await queuedStart;
      expect(kaQueued.getMode()).assertEqual('idle');
      expect(queueHooks.startCount).assertEqual(0);
      expect(queueHooks.stopCount).assertEqual(0);

      // 3b) Stop called while startContinuous is already in-flight cleans up once it resolves.
      const raceHooks = new FakeKeepAliveHooks();
      raceHooks.holdStart = true;
      const kaRace = new BackgroundKeepAlive(raceHooks);
      const startPromise = kaRace.start('yunkai-agent-loop');
      await Promise.resolve();
      const stopPromise = kaRace.stop();
      const pendingResolve: (() => void) | null = raceHooks.pendingStartResolve;
      if (pendingResolve !== null) {
        pendingResolve();
      }
      await startPromise;
      await stopPromise;
      expect(kaRace.getMode()).assertEqual('idle');
      expect(raceHooks.startCount).assertEqual(1);
      expect(raceHooks.stopCount).assertEqual(1);
    });
  });
}
