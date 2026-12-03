import { describe, it, expect } from '@ohos/hypium';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AppConfig } from '../../../main/ets/model/Types';
import { ConfigStore, PREF_APP_CONFIG } from '../../../main/ets/store/ConfigStore';
import { SkillRepo } from '../../../main/ets/store/SkillRepo';
import { TaskOperationRepo } from '../../../main/ets/store/TaskOperationRepo';
import { SECRET_ENC_PREFIX } from '../../../main/ets/store/SecretCipher';
import { CompanionHdcRelayTransport } from '../../../main/ets/service/hdc/CompanionHdcRelayTransport';
import {
  HdcActionRequest,
  HdcActionResponse,
  HdcTransport,
  parseHdcActionResponse,
  sanitizeRelayError
} from '../../../main/ets/service/hdc/HdcTransport';
import { NativeHdcDirectTransport } from '../../../main/ets/service/hdc/NativeHdcDirectTransport';
import {
  DriverPoint,
  ScreenDriver,
  ScreenDriverNode,
  ScreenDriverSnapshot
} from '../../../main/ets/service/protocol/Protocols';
import { FrameLumaGrid } from '../../../main/ets/service/screen/FrameLumaGrid';
import { PageDiffVerifier } from '../../../main/ets/service/screen/PageDiffVerifier';
import { PrivacyScreenGate } from '../../../main/ets/service/screen/PrivacyScreenGate';
import { NotificationPublisher, ScreenNotify } from '../../../main/ets/service/screen/ScreenNotify';
import { UiTestScreenDriver } from '../../../main/ets/service/screen/UiTestScreenDriver';
import { WritePlanExecutor } from '../../../main/ets/service/screen/WritePlanExecutor';
import { TrajectoryRecorder } from '../../../main/ets/service/skill/TrajectoryRecorder';
import { TrajectoryDistiller } from '../../../main/ets/service/skill/TrajectoryDistiller';
import { DeterministicReplayer } from '../../../main/ets/service/skill/DeterministicReplayer';

function appCtx(): common.Context {
  return AbilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

class MockHdcTransport implements HdcTransport {
  readonly kind: 'COMPANION_RELAY' | 'NATIVE_DIRECT' = 'COMPANION_RELAY';
  requests: HdcActionRequest[] = [];
  layoutJson: string = '{}';

  async probe(): Promise<boolean> { return true; }
  async execAction(req: HdcActionRequest): Promise<HdcActionResponse> {
    this.requests.push(req);
    if (req.action === 'dumpLayout') {
      return { ok: true, displayId: req.displayId, bundleName: 'com.demo.app', layoutJson: this.layoutJson, detail: 'ok' };
    }
    return { ok: true, displayId: req.displayId, detail: 'ok' };
  }
}

class SequenceDriver implements ScreenDriver {
  snaps: ScreenDriverSnapshot[];
  snapIdx: number = 0;
  clicks: DriverPoint[] = [];

  constructor(snaps: ScreenDriverSnapshot[]) {
    this.snaps = snaps;
  }

  async isConnected(): Promise<boolean> { return true; }
  async dumpLayout(_displayId: number): Promise<ScreenDriverSnapshot> {
    const idx = Math.min(this.snapIdx, this.snaps.length - 1);
    return this.snaps[idx];
  }
  async screenCap(_displayId: number): Promise<Uint8Array> { return new Uint8Array(0); }
  async clickAt(_displayId: number, x: number, y: number): Promise<boolean> {
    this.clicks.push({ x: x, y: y });
    this.snapIdx++;
    return true;
  }
  async swipeBetween(_displayId: number, _from: DriverPoint, _to: DriverPoint, _speed?: number): Promise<boolean> {
    this.snapIdx++;
    return true;
  }
  async pressBack(_displayId: number): Promise<boolean> {
    this.snapIdx++;
    return true;
  }
  async triggerKey(_displayId: number, _keyCode: number): Promise<boolean> {
    this.snapIdx++;
    return true;
  }
}

interface CapturedNotif {
  id: number;
  title: string;
  text: string;
}

class MockNotificationPublisher implements NotificationPublisher {
  published: CapturedNotif[] = [];
  cancelled: number[] = [];

  async publish(id: number, title: string, text: string): Promise<void> {
    this.published.push({ id: id, title: title, text: text });
  }
  async cancel(id: number): Promise<void> {
    this.cancelled.push(id);
  }
}

interface LayoutAttrsObj {
  type: string;
  bounds: string;
  bundleName?: string;
  text?: string;
  hint?: string;
  clickable?: string;
  password?: string;
}

interface LayoutNodeObj {
  attributes: LayoutAttrsObj;
  children: LayoutNodeObj[];
}

function makeSnap(bundle: string, items: Array<[string, string, number, number, boolean]>): ScreenDriverSnapshot {
  const nodes: ScreenDriverNode[] = [];
  for (let i = 0; i < items.length; i++) {
    const it = items[i];
    const node: ScreenDriverNode = {
      text: it[0],
      cls: it[1],
      bounds: { left: it[2] - 40, top: it[3] - 20, right: it[2] + 40, bottom: it[3] + 20 },
      cx: it[2],
      cy: it[3],
      clickable: it[4],
      editable: false,
      focused: false,
      checked: false,
      selected: false,
      isPassword: false
    };
    nodes.push(node);
  }
  return {
    displayId: 0,
    bundleName: bundle,
    nodes: nodes,
    rawLayoutJson: '{}',
    capturedAt: 100
  };
}

export default function phaseH3Test() {
  describe('phaseH3Test', () => {
    it('hdc_transport_sanitization_native_probe_and_encrypted_relay_token', 0, async () => {
      const secret = 'tok/super+secret==9988';
      const cleaned = sanitizeRelayError(`Bearer ${secret} failed with token=${secret}`, secret);
      expect(cleaned.includes(secret)).assertFalse();
      expect(cleaned.includes('==9988')).assertFalse();

      expect(CompanionHdcRelayTransport.isTransportAllowed('http://127.0.0.1:18765', '')).assertTrue();
      expect(CompanionHdcRelayTransport.isTransportAllowed('http://192.168.1.25:18765', 'tok')).assertTrue();
      expect(CompanionHdcRelayTransport.isTransportAllowed('http://192.168.1.25:18765', '')).assertFalse();
      expect(CompanionHdcRelayTransport.isTransportAllowed('http://evil.example.com:18765', 'tok')).assertFalse();
      expect(CompanionHdcRelayTransport.isTransportAllowed('https://relay.example.com', 'tok')).assertTrue();

      const missingDispOk = parseHdcActionResponse('{"ok":true,"detail":"ok"}', 2);
      expect(missingDispOk.ok).assertFalse();

      const badResp = parseHdcActionResponse('', 2);
      expect(badResp.ok).assertFalse();
      expect(badResp.displayId).assertEqual(2);
      expect(badResp.uncertain === true).assertTrue();

      const nativeDirect = new NativeHdcDirectTransport('127.0.0.1', 59999, 300);
      expect(await nativeDirect.probe()).assertFalse();

      const ctx = appCtx();
      const prev = await ConfigStore.load(ctx);
      try {
        const next = await ConfigStore.load(ctx);
        next.relayUrl = 'http://127.0.0.1:18765';
        next.relayToken = secret;
        await ConfigStore.save(ctx, next);

        const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
        const rawStored = (await p.get('relayToken', '')) as string;
        expect(rawStored.startsWith(SECRET_ENC_PREFIX)).assertTrue();
        expect(rawStored.includes(secret)).assertFalse();

        const loaded = await ConfigStore.load(ctx);
        expect(loaded.relayUrl).assertEqual('http://127.0.0.1:18765');
        expect(loaded.relayToken).assertEqual(secret);
      } finally {
        await ConfigStore.save(ctx, prev);
      }
    });

    it('uitest_screen_driver_parses_layout_and_routes_display_id', 0, async () => {
      const mockTransport = new MockHdcTransport();
      const layoutObj: LayoutNodeObj = {
        attributes: { type: 'root', bounds: '[0,0][1080,2400]', bundleName: 'com.demo.app' },
        children: [
          {
            attributes: { type: 'Button', text: '提交订单', bounds: '[100,200][300,280]', clickable: 'true' },
            children: []
          },
          {
            attributes: { type: 'TextInput', text: '********', hint: 'API 密钥', bounds: '[100,320][500,400]' },
            children: []
          }
        ]
      };
      mockTransport.layoutJson = JSON.stringify(layoutObj);
      const driver = new UiTestScreenDriver(mockTransport);
      const snap = await driver.dumpLayout(3);
      expect(snap.displayId).assertEqual(3);
      expect(snap.bundleName).assertEqual('com.demo.app');
      expect(snap.nodes.length >= 2).assertTrue();
      const btn = snap.nodes.find((n) => n.text === '提交订单');
      expect(btn !== undefined).assertTrue();
      if (btn !== undefined) {
        expect(btn.cx).assertEqual(200);
        expect(btn.cy).assertEqual(240);
        expect(btn.clickable).assertTrue();
      }
      const pwd = snap.nodes.find((n) => n.text.includes('API 密钥'));
      expect(pwd !== undefined && pwd.isPassword).assertTrue();

      expect(await driver.clickAt(3, 200, 240)).assertTrue();
      expect(mockTransport.requests[mockTransport.requests.length - 1].displayId).assertEqual(3);
    });

    it('page_diff_verifier_and_write_plan_executor_abort_stale_coords_and_isolated_notify_ids', 0, async () => {
      const gate = new PrivacyScreenGate();
      const snap0 = makeSnap('com.demo.shop', [['去结算', 'Button', 200, 400, true]]);
      const snap1 = makeSnap('com.demo.shop', [['确认下单', 'Button', 300, 500, true]]);
      const snapOverlay = makeSnap('com.demo.shop', [
        ['确认下单', 'Button', 300, 500, true],
        ['允许定位权限申请', 'Dialog', 300, 700, true]
      ]);

      const fp0 = PageDiffVerifier.buildFingerprint(snap0, []);
      expect(PageDiffVerifier.verifyStep(fp0, snap1, [], gate).outcome).assertEqual('VERIFIED');
      expect(PageDiffVerifier.verifyStep(fp0, snap0, [], gate).outcome).assertEqual('NO_EFFECT');
      expect(PageDiffVerifier.verifyStep(fp0, snapOverlay, [], gate).outcome).assertEqual('UNEXPECTED_OVERLAY');

      // Empty node page detects sparse pixel luma change.
      const emptySnap = makeSnap('com.demo.game', []);
      const darkArr = new Array<number>(64).fill(30);
      const brightArr = new Array<number>(64).fill(210);
      const fpSparse = PageDiffVerifier.buildFingerprint(emptySnap, darkArr);
      expect(FrameLumaGrid.gridDiffScore(darkArr, brightArr) > 0.5).assertTrue();
      expect(PageDiffVerifier.verifyStep(fpSparse, emptySnap, brightArr, gate).outcome).assertEqual('VERIFIED');

      // WritePlanExecutor stops immediately when step 2 produces NO_EFFECT (never touches step 3 stale coords).
      const ctx = appCtx();
      await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-plan-noeff');
      const notifMock = new MockNotificationPublisher();
      ScreenNotify.setPublisherForTest(notifMock);

      const seqDriver = new SequenceDriver([snap0, snap1, snap1, snap1]);
      const recorder = new TrajectoryRecorder();
      try {
        const res = await WritePlanExecutor.executePlan(
          ctx,
          seqDriver,
          null,
          gate,
          {
            planId: 'h3test-plan-noeff',
            displayId: 0,
            settleMs: 0,
            steps: [
              { actionKind: 'click', targetText: '去结算', x: 200, y: 400 },
              { actionKind: 'click', targetText: '失效按钮', x: 300, y: 500 },
              { actionKind: 'click', targetText: '绝不该点', x: 999, y: 999 }
            ]
          },
          recorder
        );
        expect(res.status).assertEqual('ABORTED_REPLAN');
        expect(res.completedSteps).assertEqual(1);
        expect(res.abortedAtStep).assertEqual(1);
        expect(seqDriver.clicks.length).assertEqual(2);
        expect(notifMock.published.some((p) => p.id === ScreenNotify.ID_PROGRESS)).assertTrue();
        expect(ScreenNotify.ID_PROGRESS).assertEqual(4001);
        expect(ScreenNotify.ID_RESULT).assertEqual(4002);
        expect(ScreenNotify.ID_TAKEOVER).assertEqual(4004);
      } finally {
        ScreenNotify.resetPublisher();
        await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-plan-noeff');
      }
    });

    it('trajectory_distiller_redacts_saves_pending_and_replayer_falls_back_cleanly', 0, async () => {
      const ctx = appCtx();
      const recorder = new TrajectoryRecorder();
      recorder.record(0, 'com.demo.notes', 'click', '新建笔记 @(120,340)', 'Button', '', 'VERIFIED', '');
      recorder.record(1, 'com.demo.notes', 'click', '完成', 'Button', '', 'VERIFIED', '跳过 password=topsecret 框');

      const skillName = `h3_distill_test_${Date.now()}`;
      let insertedId = -1;
      try {
        // Blacklisted bundle must be refused by TrajectoryDistiller.
        const bankRec = new TrajectoryRecorder();
        bankRec.record(0, 'com.alipay.alipayfinance', 'click', '转账', 'Button', '', 'VERIFIED', '');
        const bankRes = await TrajectoryDistiller.distillAndSave(ctx, 'blocked_bank', 'com.alipay.alipayfinance', bankRec, null);
        expect(bankRes.saved).assertFalse();

        // Clean bundle distills into redacted pending skill with replay_spec_json.
        const distillRes = await TrajectoryDistiller.distillAndSave(ctx, skillName, 'com.demo.notes', recorder, null);
        expect(distillRes.saved).assertTrue();
        expect(distillRes.status).assertEqual('pending');
        insertedId = distillRes.skillId;
        const stored = await SkillRepo.getByName(ctx, skillName);
        expect(stored !== null).assertTrue();
        if (stored !== null) {
          expect(stored.status).assertEqual('pending');
          expect(stored.source).assertEqual('distilled');
          expect(stored.content.includes('topsecret')).assertFalse();
          expect(stored.content.includes('@(120,340)')).assertFalse();
        }

        // Pending skill is NOT reused until approved to active.
        expect(await DeterministicReplayer.findMatchingSkill(ctx, 'com.demo.notes', skillName)).assertNull();
        await SkillRepo.updateStatus(ctx, insertedId, 'active');

        const activeSkill = await DeterministicReplayer.findMatchingSkill(ctx, 'com.demo.notes', skillName);
        expect(activeSkill !== null).assertTrue();

        if (activeSkill !== null) {
          // Live replay resolves semantic target dynamically even at shifted coordinates (444, 666).
          const gate = new PrivacyScreenGate();
          const s0 = makeSnap('com.demo.notes', [['新建笔记', 'Button', 444, 666, true]]);
          const s1 = makeSnap('com.demo.notes', [['完成', 'Button', 555, 777, true]]);
          const s2 = makeSnap('com.demo.notes', [['已保存', 'Text', 100, 100, false]]);
          const replayDriver = new SequenceDriver([s0, s1, s2]);
          await TaskOperationRepo.deleteByPlanId(ctx, `replay-${activeSkill.id}`);
          const replayRes = await DeterministicReplayer.replaySkill(ctx, activeSkill, replayDriver, null, gate, 0, 0);
          expect(replayRes.ok).assertTrue();
          expect(replayRes.fallbackToReplan).assertFalse();
          expect(replayRes.executedSteps).assertEqual(2);
          expect(replayDriver.clicks[0].x).assertEqual(444);

          const missDriver = new SequenceDriver([makeSnap('com.demo.notes', [['其它按钮', 'Button', 10, 10, true]])]);
          const missRes = await DeterministicReplayer.replaySkill(ctx, activeSkill, missDriver, null, gate, 0, 0);
          expect(missRes.ok).assertFalse();
          expect(missRes.fallbackToReplan).assertTrue();

          // Self-approval click on com.zhuolin.yunkai SkillManage is blocked by WritePlanExecutor.
          const selfDriver = new SequenceDriver([
            makeSnap('com.zhuolin.yunkai', [['通过启用', 'Button', 200, 300, true]])
          ]);
          const selfRes = await WritePlanExecutor.executePlan(ctx, selfDriver, null, gate, {
            planId: 'h3test-self-approve',
            displayId: 0,
            settleMs: 0,
            steps: [{ actionKind: 'click', targetText: '通过启用', x: 200, y: 300 }]
          });
          expect(selfRes.status).assertEqual('TAKEOVER_REQUIRED');
          expect(selfRes.reason).assertEqual('self_approval_blocked');

          // Input text parameterizes as {{input_slot}} and strips chained bounds=[...][...].
          const slotRec = new TrajectoryRecorder();
          slotRec.record(0, 'com.demo.notes', 'input_text', '备注 bounds=[1,2][3,4]', 'TextInput', 'hello world', 'VERIFIED', '');
          expect(slotRec.getSteps()[0].targetText.includes('[3,4]')).assertFalse();
          expect(slotRec.getSteps()[0].inputPreview).assertEqual('{{input_slot}}');
        }
      } finally {
        if (insertedId > 0) {
          await SkillRepo.remove(ctx, insertedId);
          const ops = await TaskOperationRepo.listUnknown(ctx);
          const prefix = `replay-${insertedId}-`;
          for (let i = 0; i < ops.length; i++) {
            if (ops[i].planId.startsWith(prefix)) {
              await TaskOperationRepo.deleteByOpId(ctx, ops[i].opId);
            }
          }
        }
        await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-self-approve');
      }
    });
  });
}
