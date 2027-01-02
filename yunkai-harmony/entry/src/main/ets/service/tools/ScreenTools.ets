import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppConfig } from '../../model/Types';
import { ImeBridge } from '../../ime/ImeBridge';
import { ImeTextInjector } from '../../ime/ImeTextInjector';
import { LlmClient } from '../LlmClient';
import { CompanionHdcRelayTransport } from '../hdc/CompanionHdcRelayTransport';
import { HdcTransport, sanitizeRelayError } from '../hdc/HdcTransport';
import { NativeHdcDirectTransport } from '../hdc/NativeHdcDirectTransport';
import { DisplayContainerRouter } from '../display/DisplayContainerRouter';
import { DisplayCapability, ScreenDriver, ScreenDriverNode } from '../protocol/Protocols';
import { InstalledAppEntry } from '../hdc/NativeHdcDirectTransport';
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

const MAX_APPS_LIST: number = 120;

const APP_KEYWORDS: string[] = [
  'music', 'qq', 'wechat', 'weixin', 'mqq', 'aweme', 'douyin', 'kuaishou', 'xhs', 'weibo',
  'bili', 'video', 'taobao', 'jd', 'pdd', 'meituan', 'ele', 'alipay', 'bank', 'map', 'amap',
  'baidu', 'browser', 'quark', 'settings', 'clock', 'calendar', 'notepad', 'camera', 'photos',
  'files', 'contacts', 'game', 'sgame', 'mihoyo', 'genshin', 'starrail', 'kugou', 'kuwo', 'luna',
  'netease', 'yunkai', 'mail', 'meeting', 'docs', 'idlefish', 'movie'
];

export function formatInstalledAppsCompact(appsJson: string): string {
  try {
    const apps = JSON.parse(appsJson) as InstalledAppEntry[];
    if (!Array.isArray(apps)) {
      return appsJson.substring(0, 4000);
    }
    const prioritized: InstalledAppEntry[] = [];
    const others: InstalledAppEntry[] = [];
    for (let i = 0; i < apps.length; i++) {
      const a = apps[i];
      const lower = `${a.label} ${a.bundle}`.toLowerCase();
      const isKnown = a.label !== a.bundle || APP_KEYWORDS.some((kw: string): boolean => lower.includes(kw));
      if (isKnown) {
        prioritized.push(a);
      } else {
        others.push(a);
      }
    }
    const merged = prioritized.concat(others).slice(0, MAX_APPS_LIST);
    const lines: string[] = [`已安装应用共 ${apps.length} 个（优先展示常用/已识别 ${merged.length} 个）：`];
    for (let i = 0; i < merged.length; i++) {
      const a = merged[i];
      lines.push(a.label !== a.bundle ? `- ${a.label} | ${a.bundle}` : `- ${a.bundle}`);
    }
    return lines.join('\n');
  } catch (_e) {
    return appsJson.substring(0, 4000);
  }
}

function formatDriverNodes(bundleName: string, nodes: ScreenDriverNode[]): string {
  const shortNodes: ScreenNode[] = [];
  for (let i = 0; i < nodes.length; i++) {
    const n = nodes[i];
    if (n.text.trim() === '' && !n.clickable && !n.editable) {
      continue;
    }
    const sn = new ScreenNode(n.text, n.cls, n.cx, n.cy, n.clickable);
    sn.isPassword = n.isPassword;
    shortNodes.push(sn);
  }
  const formatted = ScreenFormat.format(bundleName, shortNodes);
  if (formatted.length > 9000) {
    return formatted.substring(0, 9000) + '\n…（其余节点已省略，需要点击纯图标请用 screen_inspect 带 targetQuery）';
  }
  return formatted;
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

    const listAppsTool = new AgentTool();
    listAppsTool.name = 'list_apps';
    listAppsTool.description = '列出手机上已安装的应用（应用名 + bundleName），无需电脑中继，直接经本机无线调试读取。';
    listAppsTool.parametersJson = '{"type":"object","properties":{}}';
    listAppsTool.execute = async (_argsJson: string): Promise<string> => {
      try {
        if (driver instanceof UiTestScreenDriver) {
          return formatInstalledAppsCompact(await driver.listApps());
        }
        return JSON.stringify({ error: 'list_apps_requires_uitest_driver' });
      } catch (e) {
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    const openAppTool = new AgentTool();
    openAppTool.name = 'open_app';
    openAppTool.description = '根据 bundleName 拉起目标鸿蒙应用到前台（先调 list_apps 确认真实包名）。';
    openAppTool.parametersJson =
      '{"type":"object","properties":{"bundleName":{"type":"string","description":"目标应用包名"},"pkg":{"type":"string","description":"bundleName 别名"}},"required":[]}';
    openAppTool.execute = async (argsJson: string): Promise<string> => {
      try {
        const parsed = JSON.parse(argsJson) as Record<string, Object>;
        const b1 = typeof parsed['bundleName'] === 'string' ? (parsed['bundleName'] as string).trim() : '';
        const b2 = typeof parsed['pkg'] === 'string' ? (parsed['pkg'] as string).trim() : '';
        const bundle = b1 !== '' ? b1 : b2;
        if (bundle === '') {
          return '{"error":"bundleName required"}';
        }
      if (driver instanceof UiTestScreenDriver) {
          const ok = await driver.openApp(bundle);
          return JSON.stringify({
            ok: ok,
            bundleName: bundle,
            note: ok ? '应用已拉起到前台；请稍等或调用 screen_inspect 查看界面，遇到广告弹窗点关闭/跳过，再继续完成目标操作。' : '拉起失败'
          });
        }
        return JSON.stringify({ error: 'open_app_requires_uitest_driver' });
      } catch (e) {
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    const inspectTool = new AgentTool();
    inspectTool.name = 'screen_inspect';
    inspectTool.description = '检查当前屏幕界面控件树与离线 OCR；遇到自绘/游戏/无节点纯画面时自动调用视觉模型返回全屏可点击元素及像素坐标。';
    inspectTool.parametersJson =
      '{"type":"object","properties":{"displayId":{"type":"integer","minimum":0},"targetQuery":{"type":"string"}}}';
    inspectTool.execute = async (argsJson: string): Promise<string> => {
      try {
        const tStart = Date.now();
        hilog.info(0x0000, 'yunkai', 'screen_inspect start args=%{public}s', argsJson.slice(0, 120));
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
        hilog.info(0x0000, 'yunkai', 'screen_inspect done %{public}dms status=%{public}s tier=%{public}s nodes=%{public}d reason=%{public}s',
          Date.now() - tStart, out.status, out.tierUsed, out.snapshot.nodes.length, out.reason.slice(0, 80));
        if (out.status === 'NO_FRAME_AVAILABLE') {
          return JSON.stringify({ status: out.status, reason: out.reason });
        }
        return JSON.stringify({
          status: out.status,
          privacyState: out.privacyState,
          tierUsed: out.tierUsed,
          reason: out.reason,
          verifiedCandidateIndex: out.verifiedCandidateIndex,
          formattedTree: formatDriverNodes(out.snapshot.bundleName, out.snapshot.nodes)
        });
      } catch (e) {
        hilog.error(0x0000, 'yunkai', 'screen_inspect err=%{public}s', (e as Error).message);
        return JSON.stringify({ error: sanitizeRelayError((e as Error).message, cfg.relayToken) });
      }
    };

    const execTool = new AgentTool();
    execTool.name = 'screen_exec_plan';
    execTool.description = '执行 UI 操作计划（支持 click/swipe/long_press/input_text/ime_action/wait/back/home/key）。返回桌面优先用 home；input_text 优先走云开输入法直写中文，可配合 submit:true 或 ime_action 提交回车/搜索。';
    execTool.parametersJson =
      '{"type":"object","properties":{"displayId":{"type":"integer","minimum":0},"planId":{"type":"string"},"skillName":{"type":"string"},' +
      '"steps":{"type":"array","minItems":1,"items":{"type":"object","properties":{' +
      '"actionKind":{"type":"string","enum":["click","swipe","long_press","input_text","ime_action","wait","back","home","key"]},' +
      '"targetText":{"type":"string"},"targetCls":{"type":"string"},' +
      '"x":{"type":"number"},"y":{"type":"number"},' +
      '"to":{"type":"object","properties":{"x":{"type":"number"},"y":{"type":"number"}}},' +
      '"speed":{"type":"number"},"durationMs":{"type":"number"},"text":{"type":"string"},"submit":{"type":"boolean"},"expectedEpoch":{"type":"integer"},' +
      '"keyCode":{"type":"integer","description":"HarmonyOS keyCode：1=Home（返回桌面），2=Back（返回），2054=Enter（回车/搜索）；兼容 Android 习惯 3 亦映射为 Home"},"expectedBundle":{"type":"string"},"idempotencyKey":{"type":"string"}' +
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
        const hasExplicitSkillName = typeof args.skillName === 'string' && args.skillName.trim() !== '';
        if (res.status === 'COMPLETED' && (recorder.getSteps().length >= 2 || hasExplicitSkillName) &&
          !recorder.hasSensitiveEncountered()) {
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

    return [listAppsTool, openAppTool, inspectTool, execTool, replayTool, selectDisplayTool];
  }
}
