import { common } from '@kit.AbilityKit';
import { AppConfig, ChatMsg } from '../../model/Types';
import { PrivacyGate } from '../../memory/PrivacyGate';
import { SkillRepo } from '../../store/SkillRepo';
import { LlmClient, ModelRole } from '../LlmClient';
import { ScreenBlacklist, ScreenGuard } from '../screen/ScreenLogic';
import { TrajectoryRecorder, WriteActionKind } from './TrajectoryRecorder';

export interface ReplayStepSpec {
  stepIndex: number;
  actionKind: WriteActionKind;
  targetBundle?: string;
  targetText: string;
  targetCls: string;
  inputTemplate?: string;
  pitfallNote?: string;
  toX?: number;
  toY?: number;
  speed?: number;
  keyCode?: number;
}

export interface ReplaySpec {
  version: number;
  targetBundle: string;
  steps: ReplayStepSpec[];
  pitfalls: string[];
}

export interface DistillResult {
  saved: boolean;
  skillId: number;
  status: string;
  reason: string;
  replaySpec: ReplaySpec | null;
}

function containsUnsafeFieldText(val: string | undefined): boolean {
  if (val === undefined || val === '') {
    return false;
  }
  const stripped = val.replace(/\[redacted-(?:secret|idnum|bankcard)\]/g, '');
  if (stripped === '') {
    return false;
  }
  return ScreenGuard.hasSensitive(stripped) || PrivacyGate.check(stripped, 'strict') !== null;
}

export class TrajectoryDistiller {
  static buildReplaySpec(recorder: TrajectoryRecorder, explicitBundle: string = ''): ReplaySpec {
    const bundle = explicitBundle !== '' ? explicitBundle : recorder.getPrimaryBundle();
    const rawSteps = recorder.getSteps();
    const specSteps: ReplayStepSpec[] = [];
    const pitfalls: string[] = [];

    for (let i = 0; i < rawSteps.length; i++) {
      const s = rawSteps[i];
      if (s.pitfallNote !== '') {
        const hint = `步骤${i + 1}(${s.actionKind}:${s.targetText}): ${s.pitfallNote}`;
        if (!pitfalls.includes(hint)) {
          pitfalls.push(hint);
        }
      }
      if (s.verifyOutcome !== 'VERIFIED') {
        continue;
      }
      const stepSpec: ReplayStepSpec = {
        stepIndex: specSteps.length,
        actionKind: s.actionKind,
        targetBundle: s.bundleName !== '' ? s.bundleName : bundle,
        targetText: TrajectoryRecorder.redactField(s.targetText),
        targetCls: TrajectoryRecorder.redactField(s.targetCls),
        inputTemplate: s.inputPreview !== '' ? s.inputPreview : undefined,
        pitfallNote: s.pitfallNote !== '' ? TrajectoryRecorder.redactField(s.pitfallNote) : undefined,
        toX: s.toPoint !== undefined ? s.toPoint.x : undefined,
        toY: s.toPoint !== undefined ? s.toPoint.y : undefined,
        speed: s.speed,
        keyCode: s.keyCode
      };
      specSteps.push(stepSpec);
    }

    return {
      version: 1,
      targetBundle: bundle,
      steps: specSteps,
      pitfalls: pitfalls
    };
  }

  static hasSensitiveSpecFields(spec: ReplaySpec, userBlacklist: Set<string>): boolean {
    if (ScreenBlacklist.isBlocked(spec.targetBundle, userBlacklist) || containsUnsafeFieldText(spec.targetBundle)) {
      return true;
    }
    for (let i = 0; i < spec.steps.length; i++) {
      const st = spec.steps[i];
      if (st.targetBundle !== undefined && ScreenBlacklist.isBlocked(st.targetBundle, userBlacklist)) {
        return true;
      }
      if (containsUnsafeFieldText(st.targetText) ||
        containsUnsafeFieldText(st.targetCls) ||
        containsUnsafeFieldText(st.inputTemplate) ||
        containsUnsafeFieldText(st.pitfallNote)) {
        return true;
      }
    }
    for (let j = 0; j < spec.pitfalls.length; j++) {
      if (containsUnsafeFieldText(spec.pitfalls[j])) {
        return true;
      }
    }
    return false;
  }

  static renderSkillMarkdown(spec: ReplaySpec): string {
    const lines: string[] = [];
    lines.push(`目标应用: ${spec.targetBundle !== '' ? spec.targetBundle : '通用页面'}`);
    lines.push('');
    lines.push('## 脱敏动作骨架');
    for (let i = 0; i < spec.steps.length; i++) {
      const s = spec.steps[i];
      const clsInfo = s.targetCls !== '' ? `[${s.targetCls}] ` : '';
      lines.push(`${i + 1}. ${s.actionKind} ${clsInfo}"${s.targetText}"`);
    }
    if (spec.pitfalls.length > 0) {
      lines.push('');
      lines.push('## 避坑提示');
      for (let i = 0; i < spec.pitfalls.length; i++) {
        lines.push(`- ${spec.pitfalls[i]}`);
      }
    }
    return PrivacyGate.redact(lines.join('\n'), 'strict');
  }

  static async distillAndSave(
    ctx: common.Context,
    skillName: string,
    targetBundle: string,
    recorder: TrajectoryRecorder,
    cfg?: AppConfig | null,
    userBlacklist?: Set<string>
  ): Promise<DistillResult> {
    const cleanBundle = targetBundle !== '' ? targetBundle : recorder.getPrimaryBundle();
    const bl = userBlacklist !== undefined ? userBlacklist : new Set<string>();
    if (ScreenBlacklist.isBlocked(cleanBundle, bl)) {
      return { saved: false, skillId: -1, status: '', reason: `blacklisted_bundle:${cleanBundle}`, replaySpec: null };
    }
    if (recorder.hasSensitiveEncountered()) {
      return { saved: false, skillId: -1, status: '', reason: 'sensitive_trajectory_refused', replaySpec: null };
    }

    const spec = TrajectoryDistiller.buildReplaySpec(recorder, cleanBundle);
    if (spec.steps.length === 0) {
      return { saved: false, skillId: -1, status: '', reason: 'no_verified_steps_to_distill', replaySpec: null };
    }

    if (TrajectoryDistiller.hasSensitiveSpecFields(spec, bl)) {
      return { saved: false, skillId: -1, status: '', reason: 'distilled_spec_contains_sensitive_text', replaySpec: null };
    }

    let description = `自动蒸馏操作轨迹（${spec.steps.length} 步，待人工审核）`;
    const content = TrajectoryDistiller.renderSkillMarkdown(spec);

    if (cfg !== undefined && cfg !== null && cfg.baseUrl.trim() !== '' && cfg.apiKey.trim() !== '') {
      try {
        const llm = new LlmClient(cfg);
        const prompt =
          `请将以下脱敏后的 HarmonyOS 操作骨架整理成简洁的一句简介（不超过30字，只返回纯文本）：\n${content}`;
        const msg: ChatMsg = { role: 'user', content: prompt };
        const refined = await llm.chatMessageForRole(ModelRole.LIGHT, [msg], null);
        if (refined.content.trim() !== '' &&
          PrivacyGate.check(refined.content, 'strict') === null &&
          !ScreenGuard.hasSensitive(refined.content)) {
          description = refined.content.trim().slice(0, 60);
        }
      } catch (_e) {
        // Keep deterministic offline summary when LIGHT model is unavailable.
      }
    }

    const cleanName = TrajectoryRecorder.redactField(skillName).slice(0, 48);
    const id = await SkillRepo.insertWithMeta(
      ctx,
      cleanName,
      description,
      content,
      false,
      'pending',
      'distilled',
      cleanBundle,
      JSON.stringify(spec)
    );
    if (id < 0) {
      return { saved: false, skillId: -1, status: '', reason: 'skill_insert_conflict', replaySpec: spec };
    }
    return {
      saved: true,
      skillId: id,
      status: 'pending',
      reason: 'distilled_pending_review',
      replaySpec: spec
    };
  }
}
