import { common } from '@kit.AbilityKit';
import { AppConfig } from '../../model/Types';
import { ImeBridge } from '../../ime/ImeBridge';
import { ImeTextInjector } from '../../ime/ImeTextInjector';
import { LlmClient } from '../LlmClient';
import { CompanionHdcRelayTransport } from '../hdc/CompanionHdcRelayTransport';
import { HdcTransport, sanitizeRelayError } from '../hdc/HdcTransport';
import { NativeHdcDirectTransport } from '../hdc/NativeHdcDirectTransport';
import { DisplayContainerRouter } from '../display/DisplayContainerRouter';
import { DisplayCapability, ScreenDriver, ScreenDriverNode } from '../protocol/Protocols';
import { AvScreenCaptureService } from '../screen/AvScreenCaptureService';
import { PerceptionFunnel } from '../screen/PerceptionFunnel';
import { PrivacyScreenGate } from '../screen/PrivacyScreenGate';
import { ScreenFormat, ScreenNode } from '../screen/ScreenLogic';
import { UiTestScreenDriver } from '../screen/UiTestScreenDriver';
import { WritePlanExecutor, WriteStep } from '../screen/WritePlanExecutor';
import { DeterministicReplayer } from '../skill/DeterministicReplayer';
import { TrajectoryDistiller } from '../skill/TrajectoryDistiller';
import { TrajectoryRecorder } from '../skill/TrajectoryRecorder';
import { AgentTool } from './AgentTool';

interface InspectArgs {
  displayId?: number;
  targetQuery?: string;
}

interface ExecPlanArgs {
  displayId?: number;
  planId?: string;
  skillName?: string;
  steps?: WriteStep[];
}

interface ReplaySkillArgs {
  displayId?: number;
  targetBundle?: string;
  skillName?: string;
  slotInputs?: Record<string, string>;
}

interface SelectDisplayArgs {
  targetBundle?: string;
  foregroundBundle?: string;
}

interface SelectDisplayPayload {
  kind: string;
  displayId: number;
  downgradedFromVirtual: boolean;
  reason: string;
  capability: DisplayCapability;
}

function parseUserBlacklist(raw: string): Set<string> {
  const out = new Set<string>();
  const parts = raw.split(',');
  for (let i = 0; i < parts.length; i++) {
    const trimmed = parts[i].trim();
    if (trimmed !== '') {
      out.add(trimmed);
    }
  }
  return out;
}

function parseDisplayIdStrict(raw: Object | undefined): number | null {
  if (raw === undefined) {
    return 0;
  }
  if (typeof raw !== 'number' || !Number.isInteger(raw) || raw < 0) {
    return null;
  }
  return raw;
}

function formatDriverNodes(bundleName: string, nodes: ScreenDriverNode[]): string {
  const shortNodes: ScreenNode[] = [];
  for (let i = 0; i < nodes.length; i++) {
    const n = nodes[i];
    const sn = new ScreenNode(n.text, n.cls, n.cx, n.cy, n.clickable);
    sn.isPassword = n.isPassword;
    shortNodes.push(sn);
  }
  return ScreenFormat.format(bundleName, shortNodes);
}

export class ScreenTools {
  static createAll(
    ctx: common.Context,
    cfg: AppConfig,
    overrideDriver?: ScreenDriver,
    overrideGate?: PrivacyScreenGate,
    isCancelled?: () => boolean,
    overridePrimaryTransport?: HdcTransport | null,
    overrideCompanionTransport?: HdcTransport | null
  ): AgentTool[] {
    let autoPrimary: HdcTransport | null = null;
    if (overrideDriver === undefined && overridePrimaryTransport === undefined) {
      const directRaw = cfg.hdcDirectEndpoint.trim();
      if (directRaw !== '') {
        const parsedDirect = NativeHdcDirectTransport.parseEndpoint(directRaw);
        if (parsedDirect !== null) {
          autoPrimary = new NativeHdcDirectTransport(parsedDirect.host, parsedDirect.port, 15000, ctx);
        }
      }
      if (autoPrimary === null) {
        if (cfg.relayUrl.trim() === '' || cfg.relayTokenDecryptFailed) {
          return [];
        }
        if (!CompanionHdcRelayTransport.isTransportAllowed(cfg.relayUrl, cfg.relayToken)) {
          return [];
        }
        autoPrimary = new CompanionHdcRelayTransport(cfg.relayUrl, cfg.relayToken);
      }
    }

    const primaryTransport: HdcTransport | null = overridePrimaryTransport !== undefined
      ? overridePrimaryTransport
      : (overrideDriver === undefined ? autoPrimary : null);
    if (overrideDriver === undefined && primaryTransport === null) {
      return [];
    }
    const companionTransport: HdcTransport | null = overrideCompanionTransport !== undefined
      ? overrideCompanionTransport
      : null;
    const driver: ScreenDriver = overrideDriver !== undefined
      ? overrideDriver
      : new UiTestScreenDriver(primaryTransport as HdcTransport);
    const captureSvc = new AvScreenCaptureService();
    const gate: PrivacyScreenGate = overrideGate !== undefined ? overrideGate : captureSvc.gate;
    const userBlacklist = parseUserBlacklist(cfg.screenBlacklistRaw);

    const inspectTool = new AgentTool();
    inspectTool.name = 'screen_inspect';
    inspectTool.description = '检查指定屏幕当前界面控件树并在隐私闸门放行后执行离线 OCR/红框复核。';
    inspectTool.parametersJson =
      '{"type":"object","properties":{"displayId":{"type":"integer","minimum":0},"targetQuery":{"type":"string"}}}';
    inspectTool.execute = async (argsJson: string): Promise<string> => {
      try {
        const args = JSON.parse(argsJson) as InspectArgs;
        const displayId = parseDisplayIdStrict(args.displayId);
        if (displayId === null) {
          return '{"error":"invalid_display_id"}';
        }
        const out = await PerceptionFunnel.inspect({
          displayId: displayId,
          driver: driver,
          gate: gate,
          captureService: overrideGate === undefined ? captureSvc : undefined,
          llm: (cfg.baseUrl.trim() !== '' && cfg.apiKey.trim() !== '') ? new LlmClient(cfg) : null,
          targetQuery: typeof args.targetQuery === 'string' ? args.targetQuery : '',
          userBlacklist: userBlacklist
        });
        if (out.status !== 'OK' || out.privacyState !== 'VERIFIED_PLAIN') {
          return JSON.stringify({
            status: 'HUMAN_TAKEOVER_REQUIRED',
            privacyState: out.privacyState,
            reason: out.reason !== '' ? out.reason : 'frame_not_verified_plain'
          });
        }
        return JSON.stringify({
          status: out.status,
          privacyState: out.privacyState,
          tierUsed: out.tierUsed,
          verifiedCandidateIndex: out.verifiedCandidateIndex,
          formattedTree: formatDriverNodes(out.snapshot.bundleName, out.snapshot.nodes)
        });
      } catch (e) {
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    const execTool = new AgentTool();
    execTool.name = 'screen_exec_plan';
    execTool.description = '带动作前后页面差分校验执行 UI 操作计划；遇 no_effect 或意外弹窗立即中止剩余旧坐标并回传最新快照。';
    execTool.parametersJson =
      '{"type":"object","properties":{"displayId":{"type":"integer","minimum":0},"planId":{"type":"string"},"skillName":{"type":"string"},' +
      '"steps":{"type":"array","minItems":1,"items":{"type":"object","properties":{' +
      '"actionKind":{"type":"string","enum":["click","swipe","input_text","back","key"]},' +
      '"targetText":{"type":"string"},"targetCls":{"type":"string"},' +
      '"x":{"type":"number"},"y":{"type":"number"},' +
      '"to":{"type":"object","properties":{"x":{"type":"number"},"y":{"type":"number"}}},' +
      '"speed":{"type":"number"},"text":{"type":"string"},"expectedEpoch":{"type":"integer"},' +
      '"keyCode":{"type":"integer"},"expectedBundle":{"type":"string"},"idempotencyKey":{"type":"string"}' +
      '},"required":["actionKind"]}}},"required":["steps"]}';
    execTool.execute = async (argsJson: string): Promise<string> => {
      try {
        const args = JSON.parse(argsJson) as ExecPlanArgs;
        const displayId = parseDisplayIdStrict(args.displayId);
        if (displayId === null) {
          return '{"error":"invalid_display_id"}';
        }
        const steps = Array.isArray(args.steps) ? args.steps : [];
        if (steps.length === 0) {
          return '{"error":"steps array required"}';
        }
        const injector = new ImeTextInjector(ImeBridge.shared, false);
        const recorder = new TrajectoryRecorder();
        const planId = typeof args.planId === 'string' && args.planId !== '' ? args.planId : `plan-${Date.now()}`;
        const res = await WritePlanExecutor.executePlan(
          ctx,
          driver,
          injector,
          gate,
          {
            planId: planId,
            displayId: displayId,
            steps: steps,
            userBlacklist: userBlacklist,
            isCancelled: isCancelled
          },
          recorder
        );

        let distilledSkillId = -1;
        let distilledStatus = '';
        if (res.status === 'COMPLETED' && recorder.getSteps().length > 0 && !recorder.hasSensitiveEncountered()) {
          const skillName = typeof args.skillName === 'string' && args.skillName.trim() !== ''
            ? args.skillName.trim()
            : `skill_${Date.now()}`;
          const distilled = await TrajectoryDistiller.distillAndSave(
            ctx,
            skillName,
            recorder.getPrimaryBundle(),
            recorder,
            cfg,
            userBlacklist
          );
          if (distilled.saved) {
            distilledSkillId = distilled.skillId;
            distilledStatus = distilled.status;
          }
        }

        const safeLatestTree = (res.status === 'ABORTED_REPLAN' && res.latestSnapshot.nodes.length > 0)
          ? formatDriverNodes(res.latestSnapshot.bundleName, res.latestSnapshot.nodes)
          : '';
        return JSON.stringify({
          status: res.status,
          completedSteps: res.completedSteps,
          abortedAtStep: res.abortedAtStep,
          reason: sanitizeRelayError(res.reason, cfg.relayToken),
          latestBundle: res.latestSnapshot.bundleName,
          latestNodeCount: res.latestSnapshot.nodes.length,
          latestFormattedTree: safeLatestTree,
          distilledSkillId: distilledSkillId,
          distilledStatus: distilledStatus
        });
      } catch (e) {
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    const replayTool = new AgentTool();
    replayTool.name = 'screen_replay_skill';
    replayTool.description = '优先匹配已人工审核启用的蒸馏轨迹技能并执行确定性复放，失败则干净回退重规划。';
    replayTool.parametersJson =
      '{"type":"object","properties":{"displayId":{"type":"integer","minimum":0},"targetBundle":{"type":"string"},"skillName":{"type":"string"},"slotInputs":{"type":"object"}}}';
    replayTool.execute = async (argsJson: string): Promise<string> => {
      try {
        const args = JSON.parse(argsJson) as ReplaySkillArgs;
        const displayId = parseDisplayIdStrict(args.displayId);
        if (displayId === null) {
          return '{"error":"invalid_display_id"}';
        }
        const targetBundle = typeof args.targetBundle === 'string' ? args.targetBundle.trim() : '';
        const skillName = typeof args.skillName === 'string' ? args.skillName.trim() : '';
        const matched = await DeterministicReplayer.findMatchingSkill(ctx, targetBundle, skillName);
        if (matched === null) {
          return JSON.stringify({ ok: false, fallbackToReplan: true, reason: 'no_matching_active_skill' });
        }
        const injector = new ImeTextInjector(ImeBridge.shared, false);
        const replayRes = await DeterministicReplayer.replaySkill(
          ctx,
          matched,
          driver,
          injector,
          gate,
          displayId,
          120,
          userBlacklist,
          isCancelled,
          args.slotInputs
        );
        const safeTree = (replayRes.fallbackToReplan && replayRes.latestSnapshot.nodes.length > 0)
          ? formatDriverNodes(replayRes.latestSnapshot.bundleName, replayRes.latestSnapshot.nodes)
          : '';
        return JSON.stringify({
          ok: replayRes.ok,
          skillUsed: replayRes.skillUsed,
          executedSteps: replayRes.executedSteps,
          fallbackToReplan: replayRes.fallbackToReplan,
          reason: sanitizeRelayError(replayRes.reason, cfg.relayToken),
          latestBundle: replayRes.latestSnapshot.bundleName,
          latestFormattedTree: safeTree
        });
      } catch (e) {
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    const selectDisplayTool = new AgentTool();
    selectDisplayTool.name = 'screen_select_display';
    selectDisplayTool.description = '探测目标应用所需的后台隔离容器能力（优先虚拟屏，不支持时诚实降级到伴随设备或返回 UNAVAILABLE）。';
    selectDisplayTool.parametersJson =
      '{"type":"object","properties":{"targetBundle":{"type":"string"},"foregroundBundle":{"type":"string"}},"required":["targetBundle"]}';
    selectDisplayTool.execute = async (argsJson: string): Promise<string> => {
      try {
        const args = JSON.parse(argsJson) as SelectDisplayArgs;
        const targetBundle = typeof args.targetBundle === 'string' ? args.targetBundle.trim() : '';
        if (targetBundle === '') {
          return '{"error":"target_bundle_required"}';
        }
        const foregroundBundle = typeof args.foregroundBundle === 'string' ? args.foregroundBundle.trim() : '';
        const selected = await DisplayContainerRouter.selectAndPrepare(
          primaryTransport,
          companionTransport,
          gate,
          targetBundle,
          foregroundBundle
        );
        const preparedDisplayId = selected.container.displayId;
        try {
          const safeCap: DisplayCapability = {
            wmMultiScreenEnable: selected.capability.wmMultiScreenEnable,
            canCreateVirtualScreen: selected.capability.canCreateVirtualScreen,
            companionAvailable: selected.capability.companionAvailable,
            detail: sanitizeRelayError(selected.capability.detail, cfg.relayToken)
          };
          const outPayload: SelectDisplayPayload = {
            kind: selected.container.kind,
            displayId: preparedDisplayId,
            downgradedFromVirtual: selected.downgradedFromVirtual,
            reason: sanitizeRelayError(selected.reason, cfg.relayToken),
            capability: safeCap
          };
          return JSON.stringify(outPayload);
        } finally {
          await selected.container.release();
        }
      } catch (e) {
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    return [inspectTool, execTool, replayTool, selectDisplayTool];
  }
}
