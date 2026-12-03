import { describe, it, expect } from '@ohos/hypium';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { common } from '@kit.AbilityKit';
import {
  DriverPoint,
  ScreenDriver,
  ScreenDriverNode,
  ScreenDriverSnapshot
} from '../../../main/ets/service/protocol/Protocols';
import { AvScreenCaptureService } from '../../../main/ets/service/screen/AvScreenCaptureService';
import { FrameLumaGrid } from '../../../main/ets/service/screen/FrameLumaGrid';
import { OcrSpatialMerger, OcrSpan } from '../../../main/ets/service/screen/OcrSpatialMerger';
import { PerceptionFunnel } from '../../../main/ets/service/screen/PerceptionFunnel';
import { PrivacyScreenGate } from '../../../main/ets/service/screen/PrivacyScreenGate';
import { VisualGrounding } from '../../../main/ets/service/screen/VisualGrounding';
import { ImeBridge, ImeClientAdapter } from '../../../main/ets/ime/ImeBridge';
import { IME_PATTERN_UNAVAILABLE, ImeSafetyGuard } from '../../../main/ets/ime/ImeSafetyGuard';
import { ImeTextInjector } from '../../../main/ets/ime/ImeTextInjector';
import { ConfigStore } from '../../../main/ets/store/ConfigStore';

function appCtx(): common.Context {
  return AbilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

function makeSolidRgba(w: number, h: number, r: number, g: number, b: number): Uint8Array {
  const arr = new Uint8Array(w * h * 4);
  for (let i = 0; i < w * h; i++) {
    const o = i * 4;
    arr[o] = r;
    arr[o + 1] = g;
    arr[o + 2] = b;
    arr[o + 3] = 255;
  }
  return arr;
}

class FakeDriver implements ScreenDriver {
  screenCapCalls: number = 0;
  snap: ScreenDriverSnapshot;

  constructor(snap: ScreenDriverSnapshot) {
    this.snap = snap;
  }

  async isConnected(): Promise<boolean> { return true; }
  async dumpLayout(_displayId: number): Promise<ScreenDriverSnapshot> { return this.snap; }
  async screenCap(_displayId: number): Promise<Uint8Array> {
    this.screenCapCalls++;
    return new Uint8Array(0);
  }
  async clickAt(_displayId: number, _x: number, _y: number): Promise<boolean> { return true; }
  async swipeBetween(_displayId: number, _from: DriverPoint, _to: DriverPoint, _speed?: number): Promise<boolean> { return true; }
  async pressBack(_displayId: number): Promise<boolean> { return true; }
  async triggerKey(_displayId: number, _keyCode: number): Promise<boolean> { return true; }
}

class MockImeClient implements ImeClientAdapter {
  inserted: string[] = [];

  async insertText(text: string): Promise<boolean> {
    this.inserted.push(text);
    return true;
  }
  async deleteForward(_length: number): Promise<boolean> { return true; }
  async sendKeyFunction(_action: number): Promise<boolean> { return true; }
  async hideKeyboard(): Promise<void> {}
}

export default function phaseH2Test() {
  describe('phaseH2Test', () => {
    it('privacy_gate_independent_signals_paused_and_black_frame_fail_closed', 0, async () => {
      const gate = new PrivacyScreenGate();
      expect(gate.getState()).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertFalse();

      // ENTER_PRIVATE_SCENE + CONTENT_HIDE both active; CONTENT_VISIBLE alone cannot clear ENTER_PRIVATE_SCENE.
      gate.onNativeEvent({
        type: 'ENTER_PRIVATE_SCENE',
        code: 8,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 1000
      });
      gate.onNativeEvent({
        type: 'CONTENT_HIDE',
        code: 0,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 1100
      });
      const stillPrivate = gate.onNativeEvent({
        type: 'CONTENT_VISIBLE',
        code: 1,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 1200
      });
      expect(stillPrivate.state).assertEqual('KNOWN_SENSITIVE');
      expect(stillPrivate.requiresHumanTakeover).assertTrue();

      // PRIVACY_PROTECT with false flags also cannot clear active private scene.
      const stillPrivate2 = gate.onNativeEvent({
        type: 'PRIVACY_PROTECT',
        code: 0,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        payloadValid: true,
        timestamp: 1300
      });
      expect(stillPrivate2.state).assertEqual('KNOWN_SENSITIVE');

      // EXIT_PRIVATE_SCENE drops to UNKNOWN (never directly VERIFIED_PLAIN).
      const exitTr = gate.onNativeEvent({
        type: 'EXIT_PRIVATE_SCENE',
        code: 9,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 2000
      });
      expect(exitTr.state).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertFalse();

      // Black frame remains fail-closed.
      const blackGrid = FrameLumaGrid.computeRgbaLumaGrid(makeSolidRgba(32, 32, 0, 0, 0), 32, 32);
      expect(FrameLumaGrid.isMostlyBlack(blackGrid)).assertTrue();
      const blackVerify = gate.verifyFrameAndContent('com.example.demo', '首页', blackGrid, undefined, undefined, true);
      expect(blackVerify.state).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertFalse();

      // Frame without content inspection stays UNKNOWN.
      const plainGrid = FrameLumaGrid.computeRgbaLumaGrid(makeSolidRgba(32, 32, 220, 220, 220), 32, 32);
      const uninspected = gate.verifyFrameAndContent('com.example.demo', '', plainGrid, undefined, undefined, false);
      expect(uninspected.state).assertEqual('UNKNOWN');

      // Clean non-black frame + verified text -> VERIFIED_PLAIN.
      const genBefore = gate.getGeneration();
      const plainVerify = gate.verifyFrameAndContent('com.example.demo', '新闻资讯', plainGrid, undefined, genBefore, true);
      expect(plainVerify.state).assertEqual('VERIFIED_PLAIN');
      expect(gate.canSendFrameToVlm(genBefore)).assertTrue();

      // Paused capture invalidates VERIFIED_PLAIN -> UNKNOWN; RESUMED remains UNKNOWN until re-verified.
      const pausedTr = gate.onNativeEvent({
        type: 'PAUSED',
        code: 11,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 3000
      });
      expect(pausedTr.state).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertFalse();
      const resumedTr = gate.onNativeEvent({
        type: 'RESUMED',
        code: 12,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 3100
      });
      expect(resumedTr.state).assertEqual('UNKNOWN');

      // Stale generation acquired before invalidation cannot elevate gate to VERIFIED_PLAIN.
      const staleVerify = gate.verifyFrameAndContent('com.example.demo', '新闻资讯', plainGrid, undefined, genBefore, true);
      expect(staleVerify.state).assertEqual('UNKNOWN');
    });

    it('ocr_merger_visual_grounding_midflight_revocation_and_candidate_index_mapping', 0, async () => {
      const staticLabel: ScreenDriverNode = {
        text: '页面标题',
        cls: 'Text',
        bounds: { left: 20, top: 10, right: 200, bottom: 50 },
        cx: 110,
        cy: 30,
        clickable: false,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const btn: ScreenDriverNode = {
        text: '',
        cls: 'Button',
        bounds: { left: 100, top: 200, right: 300, bottom: 280 },
        cx: 200,
        cy: 240,
        clickable: true,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const spans: OcrSpan[] = [
        {
          text: '确认提交',
          cornerPoints: [{ x: 140, y: 220 }, { x: 260, y: 220 }, { x: 260, y: 260 }, { x: 140, y: 260 }]
        }
      ];

      const merged = OcrSpatialMerger.mergeOcrWithNodes([staticLabel, btn], spans);
      expect(merged.length).assertEqual(2);
      expect(merged[1].text).assertEqual('确认提交');

      // Strict sensitivity predicate applies to Tier 1 too (not only 7 keywords).
      const idCardNode: ScreenDriverNode = {
        text: '身份证 11010519900307231X',
        cls: 'Text',
        bounds: { left: 10, top: 10, right: 200, bottom: 40 },
        cx: 105,
        cy: 25,
        clickable: false,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      expect(OcrSpatialMerger.hasSensitiveContent('com.example.ok', [idCardNode], [])).assertTrue();

      // Verify PerceptionFunnel maps filtered VLM index back to mergedSnap.nodes index (index 1, not 0).
      const gate = new PrivacyScreenGate();
      const brightRgba = makeSolidRgba(120, 120, 230, 230, 230);
      const boundedBtn: ScreenDriverNode = {
        text: '',
        cls: 'Button',
        bounds: { left: 10, top: 20, right: 80, bottom: 70 },
        cx: 45,
        cy: 45,
        clickable: true,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const driver = new FakeDriver({
        displayId: 0,
        bundleName: 'com.example.ok',
        nodes: [staticLabel, boundedBtn],
        rawLayoutJson: '{}',
        capturedAt: 100
      });
      const vlmOutcome = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: driver,
        gate: gate,
        targetQuery: '点击确认提交',
        frameRgba: brightRgba,
        frameWidth: 120,
        frameHeight: 120,
        ocrOverride: async (): Promise<OcrSpan[]> => [
          {
            text: '确认提交',
            cornerPoints: [{ x: 20, y: 30 }, { x: 70, y: 30 }, { x: 70, y: 60 }, { x: 20, y: 60 }]
          }
        ],
        fakeVlmPick: async (_b64: string, annotated: Uint8Array): Promise<string> => {
          const borderIdx = (20 * 120 + 10) * 4;
          expect(annotated[borderIdx]).assertEqual(255);
          expect(annotated[borderIdx + 1]).assertEqual(45);
          expect(annotated[borderIdx + 2]).assertEqual(45);
          return '{"index":0,"confidence":0.95,"reason":"matched button"}';
        }
      });
      expect(vlmOutcome.status).assertEqual('OK');
      expect(vlmOutcome.tierUsed).assertEqual('VLM_VERIFIED');
      expect(vlmOutcome.verifiedCandidateIndex).assertEqual(1);

      // Revoking privacy during async VLM call must discard reply and block output.
      const revokedRes = await VisualGrounding.verifyCandidateWithVlm(
        gate,
        brightRgba,
        120,
        120,
        [btn],
        '提交',
        null,
        async (): Promise<string> => {
          gate.onNativeEvent({
            type: 'ENTER_PRIVATE_SCENE',
            code: 8,
            systemWindowProtection: false,
            sensitiveAppProtection: false,
            timestamp: 9999
          });
          return '{"index":0,"confidence":0.99}';
        }
      );
      expect(revokedRes.blocked).assertTrue();
      expect(revokedRes.ok).assertFalse();
    });

    it('perception_funnel_black_frame_never_runs_ocr_and_strict_block_redacts_snapshot', 0, async () => {
      // Strict-only node text (no keyword, only secret pattern) must abort Tier 1 before screenCap.
      const gateStrict = new PrivacyScreenGate();
      const strictDriver = new FakeDriver({
        displayId: 0,
        bundleName: 'com.example.notes',
        nodes: [
          {
            text: 'api_key: sk-secret123456',
            cls: 'Text',
            bounds: { left: 0, top: 0, right: 100, bottom: 40 },
            cx: 50,
            cy: 20,
            clickable: false,
            editable: false,
            focused: false,
            checked: false,
            selected: false,
            isPassword: false
          }
        ],
        rawLayoutJson: '{"secret":"api_key: sk-secret123456"}',
        capturedAt: 100
      });
      const strictOut = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: strictDriver,
        gate: gateStrict
      });
      expect(strictOut.status).assertEqual('HUMAN_TAKEOVER_REQUIRED');
      expect(strictDriver.screenCapCalls).assertEqual(0);
      expect(strictOut.snapshot.nodes.length).assertEqual(0);
      expect(strictOut.snapshot.rawLayoutJson).assertEqual('');

      // Black frame stops BEFORE OCR callback is invoked (zero OCR calls!).
      const gateBlack = new PrivacyScreenGate();
      const blackFrame = makeSolidRgba(64, 64, 0, 0, 0);
      let ocrCalls = 0;
      const blackOut = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: new FakeDriver({
          displayId: 0,
          bundleName: 'com.example.shop',
          nodes: [],
          rawLayoutJson: '{}',
          capturedAt: 200
        }),
        gate: gateBlack,
        frameRgba: blackFrame,
        frameWidth: 64,
        frameHeight: 64,
        ocrOverride: async (): Promise<OcrSpan[]> => {
          ocrCalls++;
          return [{ text: '不应该运行', cornerPoints: [{ x: 5, y: 5 }, { x: 40, y: 20 }] }];
        }
      });
      expect(blackOut.status).assertEqual('HUMAN_TAKEOVER_REQUIRED');
      expect(ocrCalls).assertEqual(0);

      // Post-OCR takeover also clears snapshot nodes/layout so blocked payload isn't leaked back.
      const gateOcr = new PrivacyScreenGate();
      const brightFrame = makeSolidRgba(64, 64, 210, 210, 210);
      const ocrBlockedOut = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: new FakeDriver({
          displayId: 0,
          bundleName: 'com.example.shop',
          nodes: [],
          rawLayoutJson: '{"leak":"should_strip"}',
          capturedAt: 300
        }),
        gate: gateOcr,
        frameRgba: brightFrame,
        frameWidth: 64,
        frameHeight: 64,
        ocrOverride: async (): Promise<OcrSpan[]> => {
          return [{ text: '请输入银行卡密码', cornerPoints: [{ x: 5, y: 5 }, { x: 50, y: 20 }] }];
        }
      });
      expect(ocrBlockedOut.status).assertEqual('HUMAN_TAKEOVER_REQUIRED');
      expect(ocrBlockedOut.snapshot.nodes.length).assertEqual(0);
      expect(ocrBlockedOut.snapshot.rawLayoutJson).assertEqual('');
    });

    it('ime_safety_guard_blocks_passwords_unknowns_epochs_and_dual_mode_grant', 0, async () => {
      const bridge = new ImeBridge();
      const client = new MockImeClient();
      const agentInjector = new ImeTextInjector(bridge, false);
      const userInjector = new ImeTextInjector(bridge, true);

      // Agent blocked when app=FULL but system=BASIC.
      bridge.setSecurityMode('FULL');
      bridge.setSystemSecurityMode('BASIC');
      const ep0 = bridge.attachSession(client, 1, 'com.example.notes');
      const sysBasicDenied = await agentInjector.injectText('hello', ep0);
      expect(sysBasicDenied.ok).assertFalse();
      expect(sysBasicDenied.method).assertEqual('BLOCKED');

      // Agent allowed ONLY when BOTH app=FULL and system=FULL AND explicit epoch supplied.
      bridge.setSystemSecurityMode('FULL');
      const missingEpochDenied = await agentInjector.injectText('no_epoch');
      expect(missingEpochDenied.ok).assertFalse();
      expect(missingEpochDenied.method).assertEqual('BLOCKED');

      const okRes = await agentInjector.injectText('中文测试🚀\n第二行', ep0);
      expect(okRes.ok).assertTrue();
      expect(okRes.method).assertEqual('IME_DIRECT');
      expect(client.inserted[client.inserted.length - 1]).assertEqual('中文测试🚀\n第二行');

      // Stale binding sequence cannot resurrect retired editor.
      const seq1 = bridge.beginBindingSequence();
      const seq2 = bridge.beginBindingSequence();
      expect(bridge.commitBindingSequence(seq1, client, 1, 'com.old')).assertEqual(-1);
      expect(bridge.hasClient()).assertFalse();
      const epSeq2 = bridge.commitBindingSequence(seq2, client, 1, 'com.new');
      expect(epSeq2 > 0).assertTrue();

      // App=BASIC blocks agent even if system=FULL, while user keystroke works.
      bridge.setSecurityMode('BASIC');
      expect((await agentInjector.injectText('blocked', epSeq2)).ok).assertFalse();
      expect((await userInjector.injectText('k', epSeq2)).ok).assertTrue();

      // Password/OTP patterns (7,8,9,11,13,15) + unavailable (-1) + unknown (99) must fail closed.
      bridge.setSecurityMode('FULL');
      bridge.setSystemSecurityMode('FULL');
      const blockedPatterns: number[] = [IME_PATTERN_UNAVAILABLE, 7, 8, 9, 11, 13, 15, 99];
      for (let i = 0; i < blockedPatterns.length; i++) {
        const ep = bridge.onEditorAttributeChanged(blockedPatterns[i]);
        const r = await agentInjector.injectText('123456', ep);
        expect(r.ok).assertFalse();
        expect(r.method).assertEqual('BLOCKED');
      }

      bridge.detachSession();
      expect((await agentInjector.injectText('after_detach', epSeq2)).ok).assertFalse();

      // ConfigStore imeSecurityMode persistence roundtrip restoring prior preference in finally.
      const ctx = appCtx();
      const prevMode = await ConfigStore.getImeSecurityMode(ctx);
      try {
        await ConfigStore.setImeSecurityMode(ctx, 'FULL');
        expect(await ConfigStore.getImeSecurityModeFresh(ctx)).assertEqual('FULL');
        await ConfigStore.setImeSecurityMode(ctx, 'BASIC');
        expect(await ConfigStore.getImeSecurityModeFresh(ctx)).assertEqual('BASIC');
      } finally {
        await ConfigStore.setImeSecurityMode(ctx, prevMode);
      }
    });

    it('native_avscreen_privacy_bridge_loads_and_reports_generation', 0, async () => {
      const svc = new AvScreenCaptureService();
      const caps = svc.getCapabilities();
      expect(caps.nativePrivacyApiLevel).assertEqual(24);
      expect(caps.supportsPrivacyProtectCallback).assertTrue();
      expect(caps.supportsPrivacyMaskStrategy).assertTrue();
      expect(caps.supportsContentChangedCallback).assertTrue();
      expect(svc.getNativeAuthGeneration() >= 1).assertTrue();
      expect(svc.getLifecycleState()).assertEqual('IDLE');
    });
  });
}
