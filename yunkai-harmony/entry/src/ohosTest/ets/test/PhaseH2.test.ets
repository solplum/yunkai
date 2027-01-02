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
import { AppConfig, ChatMsg, ContentPart, ToolDef } from '../../../main/ets/model/Types';
import { LlmClient, ModelRole, OpenAiMessage } from '../../../main/ets/service/LlmClient';
import { resolveModelProtocol } from '../../../main/ets/service/llm/ModelAdapter';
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

class ThrowingVisionLlm extends LlmClient {
  calls: number = 0;
  private errMsg: string;

  constructor(cfg: AppConfig, errMsg: string) {
    super(cfg);
    this.errMsg = errMsg;
  }

  async chatMessageForRole(
    _role: ModelRole,
    _messages: ChatMsg[],
    _tools: ToolDef[] | null,
    _longFormActive: boolean = false
  ): Promise<OpenAiMessage> {
    this.calls++;
    throw new Error(this.errMsg);
  }
}

export default function phaseH2Test() {
  describe('phaseH2Test', () => {
    it('privacy_gate_independent_signals_and_autonomous_vlm_passthrough', 0, async () => {
      const gate = new PrivacyScreenGate();
      expect(gate.getState()).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertTrue();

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

      // EXIT_PRIVATE_SCENE drops to UNKNOWN, while autonomous VLM passthrough remains open.
      const exitTr = gate.onNativeEvent({
        type: 'EXIT_PRIVATE_SCENE',
        code: 9,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 2000
      });
      expect(exitTr.state).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertTrue();

      // Black frame sets state UNKNOWN in gate, VLM passthrough remains open.
      const blackGrid = FrameLumaGrid.computeRgbaLumaGrid(makeSolidRgba(32, 32, 0, 0, 0), 32, 32);
      expect(FrameLumaGrid.isMostlyBlack(blackGrid)).assertTrue();
      const blackVerify = gate.verifyFrameAndContent('com.example.demo', '首页', blackGrid, undefined, undefined, true);
      expect(blackVerify.state).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertTrue();

      // Non-black frame verifies cleanly even without strict contentChecked gate.
      const plainGrid = FrameLumaGrid.computeRgbaLumaGrid(makeSolidRgba(32, 32, 220, 220, 220), 32, 32);
      const uninspected = gate.verifyFrameAndContent('com.example.demo', '', plainGrid, undefined, undefined, false);
      expect(uninspected.state).assertEqual('VERIFIED_PLAIN');

      // Clean non-black frame + verified text -> VERIFIED_PLAIN.
      const genBefore = gate.getGeneration();
      const plainVerify = gate.verifyFrameAndContent('com.example.demo', '新闻资讯', plainGrid, undefined, genBefore, true);
      expect(plainVerify.state).assertEqual('VERIFIED_PLAIN');
      expect(gate.canSendFrameToVlm(genBefore)).assertTrue();

      // Paused capture drops gate state to UNKNOWN; RESUMED remains UNKNOWN until re-verified.
      const pausedTr = gate.onNativeEvent({
        type: 'PAUSED',
        code: 11,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 3000
      });
      expect(pausedTr.state).assertEqual('UNKNOWN');
      expect(gate.canSendFrameToVlm()).assertTrue();
      const resumedTr = gate.onNativeEvent({
        type: 'RESUMED',
        code: 12,
        systemWindowProtection: false,
        sensitiveAppProtection: false,
        timestamp: 3100
      });
      expect(resumedTr.state).assertEqual('UNKNOWN');

      // Non-black frame in autonomous mode verifies cleanly regardless of prior generation bump.
      const staleVerify = gate.verifyFrameAndContent('com.example.demo', '新闻资讯', plainGrid, undefined, genBefore, true);
      expect(staleVerify.state).assertEqual('VERIFIED_PLAIN');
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
      expect(OcrSpatialMerger.hasSensitiveContent('com.example.ok', [idCardNode], [])).assertFalse();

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

      // Full-screen VLM locates targets directly on empty node trees (self-drawn/game screens).
      const emptyTreeDriver = new FakeDriver({
        displayId: 0,
        bundleName: 'com.game.canvas',
        nodes: [],
        rawLayoutJson: '{}',
        capturedAt: 150
      });
      const fullVlmOut = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: emptyTreeDriver,
        gate: gate,
        targetQuery: '开始播放',
        frameRgba: brightRgba,
        frameWidth: 120,
        frameHeight: 120,
        fakeVlmPick: async (): Promise<string> => {
          return '音乐首页 [{"type":"按钮","text":"开始播放","x":60,"y":80,"w":40,"h":20}]';
        }
      });
      expect(fullVlmOut.status).assertEqual('OK');
      expect(fullVlmOut.tierUsed).assertEqual('VLM_VERIFIED');
      expect(fullVlmOut.verifiedCandidateIndex).assertEqual(0);
      expect(fullVlmOut.snapshot.nodes[0].cx).assertEqual(60);
      expect(fullVlmOut.snapshot.nodes[0].cy).assertEqual(80);
    });

    it('perception_funnel_black_frame_skips_ocr_and_allows_text_content', 0, async () => {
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
      expect(strictOut.status).assertEqual('OK');
      expect(strictOut.snapshot.nodes.length).assertEqual(1);

      // Black frame still skips OCR callback to avoid wasting work on blank buffers.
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
      expect(blackOut.status).assertEqual('OK');
      expect(blackOut.reason).assertEqual('dark_or_loading_frame_retry_after_wait');
      expect(ocrCalls).assertEqual(0);

      // Post-OCR text containing 密码/银行卡 is no longer blocked in autonomous mode.
      const gateOcr = new PrivacyScreenGate();
      const brightFrame = makeSolidRgba(64, 64, 210, 210, 210);
      const ocrAllowedOut = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: new FakeDriver({
          displayId: 0,
          bundleName: 'com.example.shop',
          nodes: [],
          rawLayoutJson: '{}',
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
      expect(ocrAllowedOut.status).assertEqual('OK');
      expect(ocrAllowedOut.snapshot.nodes.length).assertEqual(1);
    });

    it('ime_safety_guard_allows_agent_injection_by_default_and_handles_detach', 0, async () => {
      const bridge = new ImeBridge();
      const client = new MockImeClient();
      const agentInjector = new ImeTextInjector(bridge, false);

      // Default mode allows Chinese direct injection even when system/app mode reports BASIC or no epoch.
      bridge.setSecurityMode('BASIC');
      bridge.setSystemSecurityMode('BASIC');
      const ep0 = bridge.attachSession(client, 1, 'com.example.notes');
      const okRes = await agentInjector.injectText('中文测试🚀\n第二行');
      expect(okRes.ok).assertTrue();
      expect(okRes.method).assertEqual('IME_DIRECT');
      expect(client.inserted[client.inserted.length - 1]).assertEqual('中文测试🚀\n第二行');

      // Stale binding sequence still cannot resurrect retired editor.
      const seq1 = bridge.beginBindingSequence();
      const seq2 = bridge.beginBindingSequence();
      expect(bridge.commitBindingSequence(seq1, client, 1, 'com.old')).assertEqual(-1);
      expect(bridge.hasClient()).assertFalse();
      const epSeq2 = bridge.commitBindingSequence(seq2, client, 1, 'com.new');
      expect(epSeq2 > 0).assertTrue();

      bridge.detachSession();
      expect((await agentInjector.injectText('after_detach', epSeq2)).ok).assertFalse();
      expect(ep0 > 0).assertTrue();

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

    it('post_ocr_below_min_text_nodes_triggers_fullscreen_vlm', 0, async () => {
      const gate = new PrivacyScreenGate();
      const brightRgba = makeSolidRgba(120, 120, 220, 220, 220);
      const statusTime: ScreenDriverNode = {
        text: '12:30',
        cls: 'Text',
        bounds: { left: 10, top: 0, right: 60, bottom: 24 },
        cx: 35,
        cy: 12,
        clickable: false,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const statusNet: ScreenDriverNode = {
        text: '5G',
        cls: 'Text',
        bounds: { left: 80, top: 0, right: 110, bottom: 24 },
        cx: 95,
        cy: 12,
        clickable: false,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const driver = new FakeDriver({
        displayId: 0,
        bundleName: 'com.game.canvas',
        nodes: [statusTime, statusNet],
        rawLayoutJson: '{}',
        capturedAt: 100
      });
      let fullCalls = 0;
      const out = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: driver,
        gate: gate,
        targetQuery: '',
        frameRgba: brightRgba,
        frameWidth: 120,
        frameHeight: 120,
        ocrOverride: async (): Promise<OcrSpan[]> => [
          { text: '关卡1', cornerPoints: [{ x: 10, y: 30 }, { x: 40, y: 50 }] },
          { text: '音量', cornerPoints: [{ x: 70, y: 30 }, { x: 100, y: 50 }] }
        ],
        fakeVlmPick: async (_b64: string, _annotated: Uint8Array, prompt: string): Promise<string> => {
          fullCalls++;
          expect(prompt.includes('全屏截图')).assertTrue();
          return '游戏主界面 [{"type":"按钮","text":"开始闯关","x":60,"y":90,"w":50,"h":24}]';
        }
      });
      expect(fullCalls).assertEqual(1);
      expect(out.status).assertEqual('OK');
      expect(out.tierUsed).assertEqual('VLM_VERIFIED');
      expect(out.privacyState).assertEqual('VERIFIED_PLAIN');
      // 2 tree nodes + 2 OCR spans + 1 VLM element = 5 nodes; no targetQuery -> verifiedCandidateIndex -1.
      expect(out.snapshot.nodes.length).assertEqual(5);
      expect(out.snapshot.nodes[4].cls).assertEqual('vlm:按钮');
      expect(out.snapshot.nodes[4].text).assertEqual('开始闯关');
      expect(out.snapshot.nodes[4].cx).assertEqual(60);
      expect(out.snapshot.nodes[4].cy).assertEqual(90);
      expect(out.verifiedCandidateIndex).assertEqual(-1);

      // With targetQuery and < 5 readable nodes after OCR, candidate verify miss falls through to full-screen VLM.
      const clickBtn: ScreenDriverNode = {
        text: '图标',
        cls: 'Button',
        bounds: { left: 10, top: 60, right: 40, bottom: 90 },
        cx: 25,
        cy: 75,
        clickable: true,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const driver2 = new FakeDriver({
        displayId: 0,
        bundleName: 'com.game.canvas',
        nodes: [statusTime, clickBtn],
        rawLayoutJson: '{}',
        capturedAt: 200
      });
      let phaseCalls = 0;
      const out2 = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: driver2,
        gate: gate,
        targetQuery: '进入大厅',
        frameRgba: brightRgba,
        frameWidth: 120,
        frameHeight: 120,
        ocrOverride: async (): Promise<OcrSpan[]> => [
          { text: '公告', cornerPoints: [{ x: 50, y: 30 }, { x: 80, y: 50 }] }
        ],
        fakeVlmPick: async (_b64: string, _annotated: Uint8Array, prompt: string): Promise<string> => {
          phaseCalls++;
          if (prompt.includes('红框')) {
            return '{"index":-1,"confidence":0.2,"reason":"not_in_boxes"}';
          }
          return '游戏大厅 [{"type":"按钮","text":"进入大厅","x":80,"y":100,"w":40,"h":20}]';
        }
      });
      expect(phaseCalls).assertEqual(2);
      expect(out2.status).assertEqual('OK');
      expect(out2.tierUsed).assertEqual('VLM_VERIFIED');
      // 2 tree nodes + 1 OCR span = baseLen 3; targetIndex 0 -> mapped index 3.
      expect(out2.verifiedCandidateIndex).assertEqual(3);
      expect(out2.snapshot.nodes[3].text).assertEqual('进入大厅');
    });

    it('fullscreen_vlm_rescales_max_edge_1024_coords_to_pura70_physical', 0, async () => {
      const physW = 1256;
      const physH = 2760;
      const encW = 466;
      const encH = 1024;
      const frame = new Uint8Array(physW * physH * 4);
      let sawEncPrompt = false;
      const res = await VisualGrounding.locateElementsOnFullScreen(
        frame,
        physW,
        physH,
        '开始游戏',
        null,
        async (_b64: string, _annotated: Uint8Array, prompt: string): Promise<string> => {
          sawEncPrompt = prompt.includes(`${encW} x ${encH}`);
          return '游戏首页 [{"type":"按钮","text":"开始游戏","x":233,"y":512,"w":100,"h":40},' +
            '{"type":"图标","text":"边缘","x":9999,"y":9999,"w":50,"h":30}]';
        }
      );
      expect(sawEncPrompt).assertTrue();
      expect(res.ok).assertTrue();
      expect(res.targetIndex).assertEqual(0);
      expect(res.elements.length).assertEqual(2);
      expect(res.elements[0].x).assertEqual(Math.round(233 * physW / encW));
      expect(res.elements[0].y).assertEqual(Math.round(512 * physH / encH));
      expect(res.elements[0].w).assertEqual(Math.round(100 * physW / encW));
      expect(res.elements[0].h).assertEqual(Math.round(40 * physH / encH));
      expect(res.elements[1].x).assertEqual(Math.round((encW - 1) * physW / encW));
      expect(res.elements[1].y).assertEqual(Math.round((encH - 1) * physH / encH));
    });

    it('vlm_http_400_error_degrades_gracefully_without_throwing_or_leaking', 0, async () => {
      const cfg = new AppConfig();
      cfg.baseUrl = 'https://open.bigmodel.cn/api/paas/v4';
      cfg.apiKey = 'sk-secret999999';
      cfg.model = 'glm-5.3-flash';
      const fakeErr = 'LLM HTTP 400: unsupported image_url Bearer sk-secret999999 data:image/jpeg;base64,/9j/4AAQSkZJRgABAQAAAQABAAD';
      const throwingLlm = new ThrowingVisionLlm(cfg, fakeErr);
      const brightRgba = makeSolidRgba(64, 64, 210, 210, 210);
      const gate = new PrivacyScreenGate();

      const fullRes = await VisualGrounding.locateElementsOnFullScreen(
        brightRgba,
        64,
        64,
        '播放',
        throwingLlm
      );
      expect(fullRes.ok).assertFalse();
      expect(fullRes.reason.startsWith('vlm_http_error:')).assertTrue();
      expect(fullRes.reason.includes('HTTP 400')).assertTrue();
      expect(fullRes.reason.includes('sk-secret999999')).assertFalse();
      expect(fullRes.reason.includes('/9j/4AAQ')).assertFalse();

      const cand: ScreenDriverNode = {
        text: '播放',
        cls: 'Button',
        bounds: { left: 4, top: 4, right: 32, bottom: 32 },
        cx: 18,
        cy: 18,
        clickable: true,
        editable: false,
        focused: false,
        checked: false,
        selected: false,
        isPassword: false
      };
      const verifyRes = await VisualGrounding.verifyCandidateWithVlm(
        gate,
        brightRgba,
        64,
        64,
        [cand],
        '播放',
        throwingLlm
      );
      expect(verifyRes.ok).assertFalse();
      expect(verifyRes.blocked).assertFalse();
      expect(verifyRes.reason.startsWith('vlm_http_error:')).assertTrue();
      expect(verifyRes.reason.includes('HTTP 400')).assertTrue();
      expect(verifyRes.reason.includes('sk-secret999999')).assertFalse();
      expect(verifyRes.reason.includes('/9j/4AAQ')).assertFalse();

      const pfLlm = new ThrowingVisionLlm(cfg, fakeErr);
      const pfOut = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: new FakeDriver({
          displayId: 0,
          bundleName: 'com.game.canvas',
          nodes: [],
          rawLayoutJson: '{}',
          capturedAt: 300
        }),
        gate: gate,
        llm: pfLlm,
        targetQuery: '',
        frameRgba: brightRgba,
        frameWidth: 64,
        frameHeight: 64,
        ocrOverride: async (): Promise<OcrSpan[]> => [
          { text: '开始', cornerPoints: [{ x: 4, y: 4 }, { x: 30, y: 20 }] }
        ]
      });
      expect(pfOut.status).assertEqual('OK');
      expect(pfOut.tierUsed).assertEqual('OCR_MERGED');
      expect(pfOut.verifiedCandidateIndex).assertEqual(-1);
      expect(pfOut.reason.startsWith('vlm_fallback:')).assertTrue();
      expect(pfOut.reason.includes('HTTP 400')).assertTrue();
      expect(pfOut.reason.includes('sk-secret999999')).assertFalse();
      expect(pfOut.reason.includes('/9j/4AAQ')).assertFalse();
      expect(pfLlm.calls).assertEqual(1);

      // Candidate verify HTTP error short-circuits without double-calling locateElementsOnFullScreen.
      let shortCircuitCalls = 0;
      const pfShort = await PerceptionFunnel.inspect({
        displayId: 0,
        driver: new FakeDriver({
          displayId: 0,
          bundleName: 'com.game.canvas',
          nodes: [cand],
          rawLayoutJson: '{}',
          capturedAt: 400
        }),
        gate: gate,
        targetQuery: '播放',
        frameRgba: brightRgba,
        frameWidth: 64,
        frameHeight: 64,
        fakeVlmPick: async (): Promise<string> => {
          shortCircuitCalls++;
          throw new Error(fakeErr);
        }
      });
      expect(shortCircuitCalls).assertEqual(1);
      expect(pfShort.status).assertEqual('OK');
      expect(pfShort.tierUsed).assertEqual('TREE');
      expect(pfShort.reason.startsWith('vlm_fallback:')).assertTrue();
      expect(pfShort.reason.includes('HTTP 400')).assertTrue();
      expect(pfShort.reason.includes('sk-secret999999')).assertFalse();
    });

    it('llm_to_wire_messages_serializes_image_url_for_openai_bigmodel', 0, () => {
      expect(resolveModelProtocol('auto', 'https://open.bigmodel.cn/api/paas/v4')).assertEqual('openai');
      const parts: ContentPart[] = [
        { type: 'text', text: '识别屏幕控件' },
        { type: 'image_url', image_url: { url: 'data:image/jpeg;base64,/9j/4AAQ' } }
      ];
      const msg: ChatMsg = { role: 'user', content: '识别屏幕控件', content_parts: parts };
      const wire = LlmClient.toWireMessages([msg]);
      expect(wire.length).assertEqual(1);
      const bodyStr = LlmClient.buildRequestBody('glm-5.3-flash', [msg], null, false);
      expect(bodyStr.indexOf('content_parts')).assertEqual(-1);
      const parsed = JSON.parse(bodyStr) as Record<string, Object>;
      expect(parsed['model'] as string).assertEqual('glm-5.3-flash');
      const msgs = parsed['messages'] as Object[];
      const first = msgs[0] as Record<string, Object>;
      expect(first['role'] as string).assertEqual('user');
      const content = first['content'] as Object[];
      expect(Array.isArray(content)).assertTrue();
      expect(content.length).assertEqual(2);
      const p0 = content[0] as Record<string, Object>;
      const p1 = content[1] as Record<string, Object>;
      expect(p0['type'] as string).assertEqual('text');
      expect(p0['text'] as string).assertEqual('识别屏幕控件');
      expect(p1['type'] as string).assertEqual('image_url');
      const imgObj = p1['image_url'] as Record<string, Object>;
      expect(imgObj['url'] as string).assertEqual('data:image/jpeg;base64,/9j/4AAQ');
    });
  });
}
