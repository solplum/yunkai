import { describe, it, expect } from '@ohos/hypium';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppConfig } from '../../../main/ets/model/Types';
import { ConfigStore, PREF_APP_CONFIG } from '../../../main/ets/store/ConfigStore';
import { SkillRepo } from '../../../main/ets/store/SkillRepo';
import { TaskOperationRepo } from '../../../main/ets/store/TaskOperationRepo';
import { SECRET_ENC_PREFIX } from '../../../main/ets/store/SecretCipher';
import { CompanionHdcRelayTransport } from '../../../main/ets/service/hdc/CompanionHdcRelayTransport';
import {
  AUTH_OK,
  CMD_KERNEL_ECHO_RAW,
  decodeHdcFrame,
  decodeHdcHandshake,
  encodeHdcFrame,
  encodeHdcHandshake,
  encodeHdcTlvBytes,
  HdcDirectClient,
  HdcDirectKeyStore,
  parseExitSentinel,
  parseHdcTlv,
  parseHdcTlvBytes,
  PREF_HDC_DIRECT_KEY,
  PREF_KEY_PRIV_ENC,
  PREF_KEY_PUB_PEM
} from '../../../main/ets/service/hdc/HdcDirectClient';
import { AGENT_SYSTEM } from '../../../main/ets/service/AgentLoop';
import { ScreenTools } from '../../../main/ets/service/tools/ScreenTools';
import {
  HdcActionRequest,
  HdcActionResponse,
  HdcTransport,
  parseHdcActionResponse,
  sanitizeRelayError
} from '../../../main/ets/service/hdc/HdcTransport';
import {
  extractMainAbilityName,
  NativeHdcDirectTransport,
  parseInstalledApps,
  resolveHdcKeyEventCommand
} from '../../../main/ets/service/hdc/NativeHdcDirectTransport';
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
  keys: number[] = [];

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
  async triggerKey(_displayId: number, keyCode: number): Promise<boolean> {
    this.keys.push(keyCode);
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

class SwitchingMockHdcTransport implements HdcTransport {
  readonly kind: 'COMPANION_RELAY' | 'NATIVE_DIRECT' = 'NATIVE_DIRECT';
  requests: HdcActionRequest[] = [];
  private dumpCount: number = 0;
  private readonly appLayoutJson: string;
  private readonly deskLayoutJson: string;

  constructor(appLayoutJson: string, deskLayoutJson: string) {
    this.appLayoutJson = appLayoutJson;
    this.deskLayoutJson = deskLayoutJson;
  }

  async probe(): Promise<boolean> { return true; }
  async execAction(req: HdcActionRequest): Promise<HdcActionResponse> {
    this.requests.push(req);
    if (req.action === 'dumpLayout') {
      this.dumpCount++;
      const useDesk = this.dumpCount >= 2;
      return {
        ok: true,
        displayId: req.displayId,
        bundleName: useDesk ? 'com.ohos.sceneboard' : 'com.demo.app',
        layoutJson: useDesk ? this.deskLayoutJson : this.appLayoutJson,
        detail: 'ok'
      };
    }
    return { ok: true, displayId: req.displayId, detail: 'ok' };
  }
}

interface SchemaKeyCodeProp {
  type?: string;
  description?: string;
}

interface SchemaActionKindProp {
  enum?: string[];
}

interface SchemaStepProps {
  actionKind?: SchemaActionKindProp;
  keyCode?: SchemaKeyCodeProp;
}

interface SchemaStepItem {
  properties?: SchemaStepProps;
}

interface SchemaStepsProp {
  items?: SchemaStepItem;
}

interface SchemaRootProps {
  steps?: SchemaStepsProp;
}

interface SchemaRoot {
  properties?: SchemaRootProps;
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
          },
          {
            attributes: { type: 'WindowScene', bounds: '[0,0][1080,121]', bundleName: 'com.ohos.sceneboard' },
            children: [
              {
                attributes: { type: 'Text', text: '20:30', bounds: '[68,42][182,101]' },
                children: []
              }
            ]
          }
        ]
      };
      mockTransport.layoutJson = JSON.stringify(layoutObj);
      const driver = new UiTestScreenDriver(mockTransport);
      const snap = await driver.dumpLayout(3);
      expect(snap.displayId).assertEqual(3);
      expect(snap.bundleName).assertEqual('com.demo.app');
      expect(snap.nodes.length >= 2).assertTrue();
      // System status bar subtree is skipped while coexisting overlay/IME bundles keep parsing anchored to the primary bundle.
      expect(snap.nodes.find((n) => n.text === '20:30') === undefined).assertTrue();
      const overlaySnap = UiTestScreenDriver.parseLayoutSnapshot(
        0,
        'com.demo.app',
        '{"attributes":{"type":"root","bounds":"[0,0][1080,2400]","bundleName":"com.huawei.hmos.inputmethod"},"children":[{"attributes":{"type":"Button","text":"搜索","bounds":"[800,2000][1040,2140]","clickable":"true"},"children":[]}]}'
      );
      expect(overlaySnap.bundleName).assertEqual('com.demo.app');
      expect(overlaySnap.nodes.find((n) => n.text === '搜索') !== undefined).assertTrue();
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
        // Autonomous mode allows distilling previously blacklisted bundles (e.g. alipay).
        const bankRec = new TrajectoryRecorder();
        bankRec.record(0, 'com.alipay.alipayfinance', 'click', '转账', 'Button', '', 'VERIFIED', '');
        const bankRes = await TrajectoryDistiller.distillAndSave(ctx, 'allowed_bank', 'com.alipay.alipayfinance', bankRec, null);
        expect(bankRes.saved).assertTrue();
        if (bankRes.skillId > 0) {
          await SkillRepo.remove(ctx, bankRes.skillId);
        }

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

          // Autonomous mode no longer blocks self-page actions with self_approval_blocked.
          const selfDriver = new SequenceDriver([
            makeSnap('com.zhuolin.yunkai', [['通过启用', 'Button', 200, 300, true]]),
            makeSnap('com.zhuolin.yunkai', [['已启用', 'Text', 200, 300, false]])
          ]);
          const selfRes = await WritePlanExecutor.executePlan(ctx, selfDriver, null, gate, {
            planId: 'h3test-self-approve',
            displayId: 0,
            settleMs: 0,
            steps: [{ actionKind: 'click', targetText: '通过启用', x: 200, y: 300 }]
          });
          expect(selfRes.status).assertEqual('COMPLETED');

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

    it('native_hdc_direct_codec_keystore_endpoint_and_screentools_wiring', 0, async () => {
      // Loopback-only endpoint allowlist: bare port, 127.0.0.1, localhost (normalized); rejects LAN & public hosts.
      const bare = NativeHdcDirectTransport.parseEndpoint('36157');
      expect(bare !== null && bare.host === '127.0.0.1' && bare.port === 36157).assertTrue();
      const loop = NativeHdcDirectTransport.parseEndpoint('127.0.0.1:41234');
      expect(loop !== null && loop.host === '127.0.0.1' && loop.port === 41234).assertTrue();
      const localName = NativeHdcDirectTransport.parseEndpoint('localhost:36157');
      expect(localName !== null && localName.host === '127.0.0.1' && localName.port === 36157).assertTrue();
      expect(NativeHdcDirectTransport.parseEndpoint('192.168.31.249:36157')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('10.0.0.1:36157')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('172.20.1.5:36157')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('8.8.8.8:36157')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('evil.example.com:36157')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('0')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('70000')).assertNull();
      expect(NativeHdcDirectTransport.parseEndpoint('')).assertNull();

      // Status-bar WindowScene appearing BEFORE app root with empty bundleName must not hijack resolvedBundle.
      const earlyBarTree = '{"attributes":{"type":"root","bounds":"[0,0][1256,2760]"},"children":[' +
        '{"attributes":{"type":"WindowScene","bounds":"[0,0][1256,121]","bundleName":"com.ohos.sceneboard"},"children":[]},' +
        '{"attributes":{"type":"root","bounds":"[0,122][1256,2760]","bundleName":"com.huawei.hmos.settings"},"children":[' +
        '{"attributes":{"type":"Text","text":"WLAN","bounds":"[100,400][300,480]"},"children":[]}]}]}';
      const earlyBarSnap = UiTestScreenDriver.parseLayoutSnapshot(0, '', earlyBarTree);
      expect(earlyBarSnap.bundleName).assertEqual('com.huawei.hmos.settings');
      expect(earlyBarSnap.nodes.find((n) => n.text === 'WLAN') !== undefined).assertTrue();

      // Wire frame & handshake protobuf roundtrip.
      const enc = new util.TextEncoder();
      const dec = util.TextDecoder.create('utf-8');
      const hsBytes = encodeHdcHandshake(AUTH_OK, 123456, '127.0.0.1:36157', enc.encodeInto('OK_PAYLOAD'));
      const frame = encodeHdcFrame(107, CMD_KERNEL_ECHO_RAW, hsBytes);
      const parsedFrame = decodeHdcFrame(frame);
      expect(parsedFrame !== null).assertTrue();
      if (parsedFrame !== null) {
        expect(parsedFrame.channelId).assertEqual(107);
        expect(parsedFrame.commandFlag).assertEqual(CMD_KERNEL_ECHO_RAW);
        expect(parsedFrame.consumedBytes).assertEqual(frame.length);
        const parsedHs = decodeHdcHandshake(parsedFrame.payload);
        expect(parsedHs.banner).assertEqual('OHOS HDC');
        expect(parsedHs.authType).assertEqual(AUTH_OK);
        expect(parsedHs.sessionId).assertEqual(123456);
        expect(parsedHs.connectKey).assertEqual('127.0.0.1:36157');
        expect(dec.decodeToString(parsedHs.buf)).assertEqual('OK_PAYLOAD');
      }

      // Byte-accurate UTF-8 TLV parsing handles multi-byte Chinese devname without desynchronizing daemonauthstatus.
      const devPart = encodeHdcTlvBytes('devname', '比比安慕希');
      const statusPart = encodeHdcTlvBytes('daemonauthstatus', 'SUCCESS');
      const combinedTlv = new Uint8Array(devPart.length + statusPart.length);
      combinedTlv.set(devPart, 0);
      combinedTlv.set(statusPart, devPart.length);
      const decodedTlv = parseHdcTlvBytes(combinedTlv);
      expect(decodedTlv.get('devname')).assertEqual('比比安慕希');
      expect(decodedTlv.get('daemonauthstatus')).assertEqual('SUCCESS');
      const waitTlv = parseHdcTlv('daemonauthstatus4               WAIT');
      expect(waitTlv.get('daemonauthstatus')).assertEqual('WAIT');

      // Exit sentinel parser handles CRLF and rejects trailing garbage.
      const okSent = parseExitSentinel('7.0.0.1\r\n__YK_RC_abc__=0\r\n', '__YK_RC_abc__');
      expect(okSent.found && okSent.exitCode === 0 && okSent.stdout === '7.0.0.1').assertTrue();
      const badSent = parseExitSentinel('out\n__YK_RC_abc__=0junk\n', '__YK_RC_abc__');
      expect(badSent.found).assertFalse();

      // Input coordinate guards reject NaN, Infinity, and negative values cleanly.
      const ctx = appCtx();
      const guarded = new NativeHdcDirectTransport('127.0.0.1', 36157, 1000, ctx);
      expect((await guarded.execAction({ action: 'clickAt', displayId: 0, x: NaN, y: 10 })).ok).assertFalse();
      expect((await guarded.execAction({ action: 'clickAt', displayId: 0, x: Infinity, y: 10 })).ok).assertFalse();
      expect((await guarded.execAction({ action: 'swipeBetween', displayId: 0, x: -1, y: 0, x2: 10, y2: 10 })).ok).assertFalse();
      expect((await guarded.execAction({ action: 'triggerKey', displayId: 0, keyCode: NaN })).ok).assertFalse();

      // Oversized frame header/data length is rejected.
      const hugeFrame = new Uint8Array(11);
      hugeFrame[0] = 0x48;
      hugeFrame[1] = 0x57;
      hugeFrame[4] = 0x01;
      hugeFrame[5] = 0x20; // headSize = 8192 > MAX_HEAD_SIZE(4096)
      let hugeRejected = false;
      try {
        decodeHdcFrame(hugeFrame);
      } catch (_e) {
        hugeRejected = true;
      }
      expect(hugeRejected).assertTrue();

      // RSA-3072 direct keypair is HUKS-encrypted at rest (and migrates any legacy plaintext probe files).
      const keyMat = await HdcDirectKeyStore.loadOrCreateKey(ctx);
      expect(keyMat.pubPem.startsWith('-----BEGIN PUBLIC KEY-----')).assertTrue();
      const keyPref = await preferences.getPreferences(ctx, PREF_HDC_DIRECT_KEY);
      const privEnc = (await keyPref.get(PREF_KEY_PRIV_ENC, '')) as string;
      const pubStored = (await keyPref.get(PREF_KEY_PUB_PEM, '')) as string;
      expect(privEnc.startsWith(SECRET_ENC_PREFIX)).assertTrue();
      expect(pubStored.startsWith('-----BEGIN PUBLIC KEY-----')).assertTrue();
      expect(await fs.access(`${ctx.filesDir}/hdc_direct_probe_priv.der`)).assertFalse();
      expect(await fs.access(`${ctx.filesDir}/hdc_direct_probe_pub.pem`)).assertFalse();

      // ConfigStore persists hdcDirectEndpoint and ScreenTools registers 6 tools with relayUrl empty.
      const prev = await ConfigStore.load(ctx);
      try {
        const next = await ConfigStore.load(ctx);
        next.hdcDirectEndpoint = '36157';
        next.relayUrl = '';
        next.relayToken = '';
        await ConfigStore.save(ctx, next);
        const reloaded = await ConfigStore.load(ctx);
        expect(reloaded.hdcDirectEndpoint).assertEqual('36157');
        const directTools = ScreenTools.createAll(ctx, reloaded);
        expect(directTools.length).assertEqual(6);
      } finally {
        await ConfigStore.save(ctx, prev);
      }
    });

    it('native_hdc_direct_live_e2e_when_configured', 0, async () => {
      interface DirectE2eCfg {
        host?: string;
        port?: number;
      }
      interface DirectE2eReport {
        host: string;
        port: number;
        probeOk: boolean;
        probeDetail: string;
        capsOk: boolean;
        capsJson: string;
        dumpOk: boolean;
        targetBundle: string;
        beforeNodeCount: number;
        afterNodeCount: number;
        capOk: boolean;
        capBytes: number;
        capHeaderHex: string;
        clickedText: string;
        clickOk: boolean;
        clickX: number;
        clickY: number;
        diffOutcome: string;
        backOk: boolean;
        error: string;
        elapsedMs: number;
      }

      const ctx = appCtx();
      const cfgPath = `${ctx.filesDir}/hdc_direct_e2e_cfg.json`;
      if (!(await fs.access(cfgPath))) {
        return;
      }
      const stat = await fs.stat(cfgPath);
      const cf = await fs.open(cfgPath, fs.OpenMode.READ_ONLY);
      let cfgText = '';
      try {
        const ab = new ArrayBuffer(stat.size);
        const n = await fs.read(cf.fd, ab);
        cfgText = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(ab.slice(0, n)));
        if (cfgText.length > 0 && cfgText.charCodeAt(0) === 0xfeff) {
          cfgText = cfgText.slice(1);
        }
      } finally {
        await fs.close(cf);
      }
      const cfg = JSON.parse(cfgText) as DirectE2eCfg;
      const host = typeof cfg.host === 'string' && cfg.host.trim() !== '' ? cfg.host.trim() : '127.0.0.1';
      const port = typeof cfg.port === 'number' ? cfg.port : 0;
      if (!Number.isInteger(port) || port <= 0) {
        return;
      }

      const started = Date.now();
      const report: DirectE2eReport = {
        host: host,
        port: port,
        probeOk: false,
        probeDetail: '',
        capsOk: false,
        capsJson: '',
        dumpOk: false,
        targetBundle: '',
        beforeNodeCount: 0,
        afterNodeCount: 0,
        capOk: false,
        capBytes: 0,
        capHeaderHex: '',
        clickedText: '',
        clickOk: false,
        clickX: 0,
        clickY: 0,
        diffOutcome: '',
        backOk: false,
        error: '',
        elapsedMs: 0
      };

      const client = HdcDirectClient.getShared(host, port, ctx, 15000, 20000);
      const transport = new NativeHdcDirectTransport(host, port, 15000, ctx, 20000, true);
      const driver = new UiTestScreenDriver(transport);
      const gate = new PrivacyScreenGate();
      try {
        const pResp = await transport.execAction({ action: 'probe', displayId: 0 });
        report.probeOk = pResp.ok;
        report.probeDetail = pResp.detail;

        const cResp = await transport.execAction({ action: 'probeCapabilities', displayId: 0 });
        report.capsOk = cResp.ok;
        report.capsJson = cResp.capabilitiesJson !== undefined ? cResp.capabilitiesJson : '';

        // Launch real system app (com.huawei.hmos.settings) via direct HDC to prove true cross-app control.
        await client.execShell('aa start -a com.huawei.hmos.settings.MainAbility -b com.huawei.hmos.settings', true, 10000);
        await new Promise<void>((resolve) => { setTimeout(() => { resolve(); }, 1800); });

        const snapBefore = await driver.dumpLayout(0);
        report.targetBundle = snapBefore.bundleName;
        report.beforeNodeCount = snapBefore.nodes.length;
        report.dumpOk = snapBefore.bundleName === 'com.huawei.hmos.settings' && snapBefore.nodes.length >= 5;

        const imgBytes = await driver.screenCap(0);
        report.capBytes = imgBytes.length;
        if (imgBytes.length >= 4) {
          const hexChars = '0123456789abcdef';
          let hx = '';
          for (let i = 0; i < 4; i++) {
            hx += hexChars.charAt((imgBytes[i] >> 4) & 0x0f) + hexChars.charAt(imgBytes[i] & 0x0f);
          }
          report.capHeaderHex = hx;
          report.capOk = imgBytes.length > 10240 && (hx.startsWith('ffd8') || hx === '89504e47');
          const capFile = await fs.open(
            `${ctx.filesDir}/hdc_direct_e2e_cap.jpg`,
            fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE
          );
          try {
            const copy = new Uint8Array(imgBytes.length);
            copy.set(imgBytes);
            await fs.write(capFile.fd, copy.buffer);
          } finally {
            await fs.close(capFile);
          }
        }

        // Click a real Settings item and verify real UI change via PageDiffVerifier.
        const preferredLabels = ['WLAN', '蓝牙', '显示和亮度', '声音和振动', '通知和状态栏', '关于手机'];
        let targetNode = snapBefore.nodes.find((n) => preferredLabels.includes(n.text.trim()) && n.cy > 250 && n.cy < 2400);
        if (targetNode === undefined) {
          targetNode = snapBefore.nodes.find((n) => n.clickable && n.cy > 300 && n.cy < 2200);
        }
        if (targetNode !== undefined) {
          report.clickedText = targetNode.text;
          report.clickX = targetNode.cx;
          report.clickY = targetNode.cy;
          const fpBefore = PageDiffVerifier.buildFingerprint(snapBefore, []);
          report.clickOk = await driver.clickAt(0, targetNode.cx, targetNode.cy);
          await new Promise<void>((resolve) => { setTimeout(() => { resolve(); }, 1500); });
          const snapAfter = await driver.dumpLayout(0);
          report.afterNodeCount = snapAfter.nodes.length;
          report.diffOutcome = PageDiffVerifier.verifyStep(fpBefore, snapAfter, [], gate).outcome;
          report.backOk = await driver.pressBack(0);
        }
      } catch (e) {
        report.error = (e as Error).message;
      } finally {
        await transport.close();
        report.elapsedMs = Date.now() - started;
        const outBytes = new util.TextEncoder().encodeInto(JSON.stringify(report));
        const copyOut = new Uint8Array(outBytes.length);
        copyOut.set(outBytes);
        const rf = await fs.open(
          `${ctx.filesDir}/hdc_direct_e2e_result.json`,
          fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE
        );
        try {
          await fs.write(rf.fd, copyOut.buffer);
        } finally {
          await fs.close(rf);
        }
      }

      expect(report.probeOk).assertTrue();
      expect(report.capsOk).assertTrue();
      expect(report.dumpOk).assertTrue();
      expect(report.capOk).assertTrue();
      expect(report.clickOk).assertTrue();
      expect(report.diffOutcome).assertEqual('VERIFIED');
      expect(report.backOk).assertTrue();
    });
    it('h3_native_direct_tools_and_fuzzy_agent_loop_prompt', 0, () => {
      const cfg = new AppConfig();
      cfg.hdcDirectEndpoint = '127.0.0.1:8710';
      const tools = ScreenTools.createAll(appCtx(), cfg);
      const names = tools.map((t): string => t.name);
      expect(names.includes('list_apps')).assertTrue();
      expect(names.includes('open_app')).assertTrue();
      expect(names.includes('screen_inspect')).assertTrue();
      expect(names.includes('screen_exec_plan')).assertTrue();
      expect(names.includes('screen_replay_skill')).assertTrue();
      expect(AGENT_SYSTEM.includes('放我喜欢的音乐')).assertTrue();
      expect(AGENT_SYSTEM.includes('core_memory_append')).assertTrue();
      expect(AGENT_SYSTEM.includes('long_press')).assertTrue();
      expect(AGENT_SYSTEM.includes('ime_action')).assertTrue();
      expect(AGENT_SYSTEM.includes('wait')).assertTrue();

      const apps = parseInstalledApps('ID: 100:\n\tcom.huawei.hmos.browser\n\tcom.huawei.hmos.settings\n');
      expect(apps.length).assertEqual(2);
      expect(apps[0].label).assertEqual('浏览器');
      expect(apps[1].label).assertEqual('设置');

      const settingsDump = 'com.huawei.hmos.settings:\n' +
        '{"entryModuleName":"phone_settings","hapModuleInfos":[{"moduleName":"phone_settings","abilityInfos":[' +
        '{"name":"OobeTestAbility","skills":[]},' +
        '{"name":"com.huawei.hmos.settings.MainAbility","skills":[{"actions":["action.system.home","ohos.want.action.viewData"],"entities":["entity.system.home"]}]}' +
        ']}]}';
      expect(extractMainAbilityName(settingsDump)).assertEqual('com.huawei.hmos.settings.MainAbility');

      const browserDump = 'com.huawei.hmos.browser:\n' +
        '{"entryModuleName":"entry","hapModuleInfos":[{"moduleName":"entry","abilityInfos":[' +
        '{"name":"MainAbility","skills":[{"actions":["action.system.home"],"entities":["entity.system.home"]}]}' +
        ']}]}';
      expect(extractMainAbilityName(browserDump)).assertEqual('MainAbility');
    });

    it('home_action_press_home_key_mapping_and_desktop_long_press_schema', 0, async () => {
      // Pure HDC keyEvent mapping: pressHome / keyCode=1 / Android-habit keyCode=3 all resolve to Home.
      expect(resolveHdcKeyEventCommand(1)).assertEqual('uitest uiInput keyEvent Home');
      expect(resolveHdcKeyEventCommand(3)).assertEqual('uitest uiInput keyEvent Home');
      expect(resolveHdcKeyEventCommand(2)).assertEqual('uitest uiInput keyEvent 2');
      expect(resolveHdcKeyEventCommand(2054)).assertEqual('uitest uiInput keyEvent 2054');

      // UiTestScreenDriver.pressHome dispatches { action: 'pressHome', displayId }.
      const mockTransport = new MockHdcTransport();
      const layoutObj: LayoutNodeObj = {
        attributes: { type: 'root', bounds: '[0,0][1080,2400]', bundleName: 'com.demo.app' },
        children: [{ attributes: { type: 'Text', text: '页面A', bounds: '[100,200][300,280]' }, children: [] }]
      };
      mockTransport.layoutJson = JSON.stringify(layoutObj);
      const uiDriver = new UiTestScreenDriver(mockTransport);
      expect(await uiDriver.pressHome(0)).assertTrue();
      const lastReq = mockTransport.requests[mockTransport.requests.length - 1];
      expect(lastReq.action).assertEqual('pressHome');
      expect(lastReq.displayId).assertEqual(0);

      // WritePlanExecutor executes 'home' via UiTestScreenDriver.pressHome and falls back to triggerKey(1) for non-UiTest drivers.
      const ctx = appCtx();
      const gate = new PrivacyScreenGate();
      const appLayout: LayoutNodeObj = {
        attributes: { type: 'root', bounds: '[0,0][1080,2400]', bundleName: 'com.demo.app' },
        children: [{ attributes: { type: 'Text', text: '应用内', bounds: '[100,200][300,280]' }, children: [] }]
      };
      const deskLayout: LayoutNodeObj = {
        attributes: { type: 'root', bounds: '[0,0][1080,2400]', bundleName: 'com.ohos.sceneboard' },
        children: [{ attributes: { type: 'Text', text: '设置', bounds: '[100,600][220,660]' }, children: [] }]
      };
      const switchingTransport = new SwitchingMockHdcTransport(JSON.stringify(appLayout), JSON.stringify(deskLayout));
      const switchingDriver = new UiTestScreenDriver(switchingTransport);
      const uiRecorder = new TrajectoryRecorder();
      await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-plan-home-ui');
      await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-plan-home-fb');
      try {
        const uiRes = await WritePlanExecutor.executePlan(
          ctx,
          switchingDriver,
          null,
          gate,
          { planId: 'h3test-plan-home-ui', displayId: 0, settleMs: 0, steps: [{ actionKind: 'home' }] },
          uiRecorder
        );
        expect(uiRes.status).assertEqual('COMPLETED');
        expect(uiRes.completedSteps).assertEqual(1);
        expect(switchingTransport.requests.some((r) => r.action === 'pressHome' && r.displayId === 0)).assertTrue();
        expect(uiRecorder.getSteps().length).assertEqual(1);
        expect(uiRecorder.getSteps()[0].actionKind).assertEqual('home');

        const snapApp = makeSnap('com.demo.app', [['应用内', 'Text', 200, 300, false]]);
        const snapDesk = makeSnap('com.ohos.sceneboard', [['设置', 'Text', 200, 600, true]]);
        const seqDriver = new SequenceDriver([snapApp, snapDesk]);
        const fbRes = await WritePlanExecutor.executePlan(
          ctx,
          seqDriver,
          null,
          gate,
          { planId: 'h3test-plan-home-fb', displayId: 0, settleMs: 0, steps: [{ actionKind: 'home' }] }
        );
        expect(fbRes.status).assertEqual('COMPLETED');
        expect(seqDriver.keys.length).assertEqual(1);
        expect(seqDriver.keys[0]).assertEqual(1);
      } finally {
        await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-plan-home-ui');
        await TaskOperationRepo.deleteByPlanId(ctx, 'h3test-plan-home-fb');
      }

      // ScreenTools schema exposes 'home' and HarmonyOS keyCode docs; AGENT_SYSTEM guides home & desktop icon offset.
      const cfg = new AppConfig();
      cfg.hdcDirectEndpoint = '127.0.0.1:8710';
      const tools = ScreenTools.createAll(ctx, cfg);
      const execTool = tools.find((t) => t.name === 'screen_exec_plan');
      expect(execTool !== undefined).assertTrue();
      if (execTool !== undefined) {
        expect(execTool.description.includes('home')).assertTrue();
        const schema = JSON.parse(execTool.parametersJson) as SchemaRoot;
        const actionEnum = schema.properties?.steps?.items?.properties?.actionKind?.enum;
        expect(actionEnum !== undefined && actionEnum.includes('home')).assertTrue();
        const keyCodeDesc = schema.properties?.steps?.items?.properties?.keyCode?.description;
        expect(keyCodeDesc !== undefined).assertTrue();
        if (keyCodeDesc !== undefined) {
          expect(keyCodeDesc.includes('1=Home')).assertTrue();
          expect(keyCodeDesc.includes('2=Back')).assertTrue();
          expect(keyCodeDesc.includes('2054=Enter')).assertTrue();
        }
      }
      expect(AGENT_SYSTEM.includes('home')).assertTrue();
      expect(AGENT_SYSTEM.includes('80-120px')).assertTrue();
      expect(AGENT_SYSTEM.includes('com.ohos.sceneboard')).assertTrue();
    });
  });
}
