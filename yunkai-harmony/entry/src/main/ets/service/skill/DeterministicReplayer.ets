import { common } from '@kit.AbilityKit';
import { AgentSkill } from '../../model/Types';
import { SkillRepo } from '../../store/SkillRepo';
import { TaskOperationRepo } from '../../store/TaskOperationRepo';
import {
  ScreenDriver,
  ScreenDriverNode,
  ScreenDriverSnapshot,
  TextInjector
} from '../protocol/Protocols';
import { OcrSpatialMerger } from '../screen/OcrSpatialMerger';
import { PrivacyScreenGate } from '../screen/PrivacyScreenGate';
import { ScreenNotify } from '../screen/ScreenNotify';
import { WritePlanExecutor, WriteStep } from '../screen/WritePlanExecutor';
import { ReplaySpec, ReplayStepSpec } from './TrajectoryDistiller';

export interface ReplayOutcome {
  ok: boolean;
  skillUsed: string;
  executedSteps: number;
  fallbackToReplan: boolean;
  latestSnapshot: ScreenDriverSnapshot;
  reason: string;
}

function emptyRedactedSnap(displayId: number, bundleName: string): ScreenDriverSnapshot {
  return {
    displayId: displayId,
    bundleName: bundleName,
    nodes: [],
    rawLayoutJson: '',
    capturedAt: Date.now()
  };
}

export class DeterministicReplayer {
  static parseReplaySpec(rawJson: string): ReplaySpec | null {
    if (rawJson.trim() === '') {
      return null;
    }
    try {
      const obj = JSON.parse(rawJson) as ReplaySpec;
      if (obj.version !== 1 || !Array.isArray(obj.steps) || obj.steps.length === 0) {
        return null;
      }
      return obj;
    } catch (_e) {
      return null;
    }
  }

  static async findMatchingSkill(
    ctx: common.Context,
    bundleName: string,
    explicitSkillName?: string
  ): Promise<AgentSkill | null> {
    const active = await SkillRepo.listActive(ctx);
    for (let i = 0; i < active.length; i++) {
      const s = active[i];
      if (s.replaySpecJson.trim() === '') {
        continue;
      }
      if (explicitSkillName !== undefined && explicitSkillName !== '' && s.name !== explicitSkillName) {
        continue;
      }
      if (bundleName !== '' && s.targetBundle !== '' && s.targetBundle !== bundleName) {
        continue;
      }
      if (DeterministicReplayer.parseReplaySpec(s.replaySpecJson) !== null) {
        return s;
      }
    }
    return null;
  }

  static matchNodeForStep(snap: ScreenDriverSnapshot, step: ReplayStepSpec): ScreenDriverNode | null {
    const needle = step.targetText.trim();
    if (needle === '') {
      return null;
    }
    const exactMatches: ScreenDriverNode[] = [];
    const partialMatches: ScreenDriverNode[] = [];
    for (let i = 0; i < snap.nodes.length; i++) {
      const n = snap.nodes[i];
      const clsMatches = step.targetCls === '' || n.cls === step.targetCls;
      if (n.text === needle && clsMatches) {
        exactMatches.push(n);
      } else if (n.text.includes(needle) && clsMatches && (n.clickable || n.editable)) {
        partialMatches.push(n);
      }
    }
    if (exactMatches.length === 1) {
      return exactMatches[0];
    }
    if (exactMatches.length > 1) {
      return null;
    }
    if (partialMatches.length === 1) {
      return partialMatches[0];
    }
    return null;
  }

  static async replaySkill(
    ctx: common.Context,
    skill: AgentSkill,
    driver: ScreenDriver,
    textInjector: TextInjector | null,
    gate: PrivacyScreenGate,
    displayId: number = 0,
    settleMs: number = 120,
    userBlacklist?: Set<string>,
    isCancelled?: () => boolean,
    slotInputs?: Record<string, string>
  ): Promise<ReplayOutcome> {
    if (!Number.isInteger(displayId) || displayId < 0) {
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: false,
        latestSnapshot: emptyRedactedSnap(0, skill.targetBundle),
        reason: `invalid_display_id:${displayId}`
      };
    }

    if (skill.status !== 'active') {
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: true,
        latestSnapshot: emptyRedactedSnap(displayId, skill.targetBundle),
        reason: `skill_not_active:${skill.status}`
      };
    }

    const spec = DeterministicReplayer.parseReplaySpec(skill.replaySpecJson);
    if (spec === null) {
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: true,
        latestSnapshot: emptyRedactedSnap(displayId, skill.targetBundle),
        reason: 'invalid_replay_spec'
      };
    }

    await TaskOperationRepo.ensureRecovered(ctx);
    if (await TaskOperationRepo.isLocked(ctx)) {
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: false,
        latestSnapshot: emptyRedactedSnap(displayId, skill.targetBundle),
        reason: 'locked_unknown_requires_manual_resolution'
      };
    }

    if (gate.isHardwarePrivacyActive() || gate.getState() === 'KNOWN_SENSITIVE') {
      await ScreenNotify.notifyTakeover(gate.getLastReason());
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: false,
        latestSnapshot: emptyRedactedSnap(displayId, skill.targetBundle),
        reason: gate.getLastReason()
      };
    }

    let currentSnap = await driver.dumpLayout(displayId);
    if (currentSnap.displayId !== displayId) {
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: true,
        latestSnapshot: emptyRedactedSnap(displayId, ''),
        reason: `display_id_mismatch:${currentSnap.displayId}!=${displayId}`
      };
    }

    const bl = userBlacklist !== undefined ? userBlacklist : new Set<string>();
    if (OcrSpatialMerger.hasSensitiveContent(currentSnap.bundleName, currentSnap.nodes, [], bl)) {
      gate.markBlocked(`replay_sensitive:${currentSnap.bundleName}`);
      await ScreenNotify.notifyTakeover(`检测到敏感界面：${currentSnap.bundleName}`);
      return {
        ok: false,
        skillUsed: skill.name,
        executedSteps: 0,
        fallbackToReplan: false,
        latestSnapshot: emptyRedactedSnap(displayId, currentSnap.bundleName),
        reason: 'replay_sensitive_blocked'
      };
    }

    let completed = 0;
    const replaySessionId = `replay-${skill.id}-${Date.now()}`;

    for (let i = 0; i < spec.steps.length; i++) {
      if (isCancelled !== undefined && isCancelled()) {
        return {
          ok: false,
          skillUsed: skill.name,
          executedSteps: completed,
          fallbackToReplan: false,
          latestSnapshot: currentSnap,
          reason: 'cancelled_by_user'
        };
      }

      const stepSpec = spec.steps[i];
      const expectedStepBundle = stepSpec.targetBundle !== undefined && stepSpec.targetBundle !== ''
        ? stepSpec.targetBundle
        : spec.targetBundle;
      if (expectedStepBundle !== '' && currentSnap.bundleName !== '' && currentSnap.bundleName !== expectedStepBundle) {
        return {
          ok: false,
          skillUsed: skill.name,
          executedSteps: completed,
          fallbackToReplan: true,
          latestSnapshot: currentSnap,
          reason: `replay_bundle_mismatch:${expectedStepBundle}!=${currentSnap.bundleName}`
        };
      }

      const ws: WriteStep = {
        actionKind: stepSpec.actionKind,
        targetText: stepSpec.targetText,
        targetCls: stepSpec.targetCls,
        expectedBundle: expectedStepBundle !== '' ? expectedStepBundle : undefined,
        idempotencyKey: `${replaySessionId}-s${i}`
      };

      if (stepSpec.actionKind === 'click') {
        const matched = DeterministicReplayer.matchNodeForStep(currentSnap, stepSpec);
        if (matched === null) {
          return {
            ok: false,
            skillUsed: skill.name,
            executedSteps: completed,
            fallbackToReplan: true,
            latestSnapshot: currentSnap,
            reason: `target_not_found_or_ambiguous:${stepSpec.targetText}`
          };
        }
        ws.x = matched.cx;
        ws.y = matched.cy;
      } else if (stepSpec.actionKind === 'swipe') {
        if (stepSpec.toX === undefined || stepSpec.toY === undefined) {
          return {
            ok: false,
            skillUsed: skill.name,
            executedSteps: completed,
            fallbackToReplan: true,
            latestSnapshot: currentSnap,
            reason: 'replay_swipe_missing_endpoints'
          };
        }
        const matchedFrom = DeterministicReplayer.matchNodeForStep(currentSnap, stepSpec);
        ws.x = matchedFrom !== null ? matchedFrom.cx : 0;
        ws.y = matchedFrom !== null ? matchedFrom.cy : 0;
        ws.to = { x: stepSpec.toX, y: stepSpec.toY };
        ws.speed = stepSpec.speed;
      } else if (stepSpec.actionKind === 'key') {
        if (stepSpec.keyCode === undefined || stepSpec.keyCode <= 0) {
          return {
            ok: false,
            skillUsed: skill.name,
            executedSteps: completed,
            fallbackToReplan: true,
            latestSnapshot: currentSnap,
            reason: 'replay_key_missing_keycode'
          };
        }
        ws.keyCode = stepSpec.keyCode;
      } else if (stepSpec.actionKind === 'input_text') {
        const template = stepSpec.inputTemplate !== undefined ? stepSpec.inputTemplate : '';
        if (template === '{{input_slot}}') {
          const resolvedSlot = slotInputs !== undefined && slotInputs['input'] !== undefined ? slotInputs['input'] : '';
          if (resolvedSlot === '') {
            return {
              ok: false,
              skillUsed: skill.name,
              executedSteps: completed,
              fallbackToReplan: true,
              latestSnapshot: currentSnap,
              reason: 'replay_input_slot_required'
            };
          }
          ws.text = resolvedSlot;
        } else {
          ws.text = template;
        }
      }

      const singleOutcome = await WritePlanExecutor.executePlan(
        ctx,
        driver,
        textInjector,
        gate,
        {
          planId: `${replaySessionId}-p${i}`,
          displayId: displayId,
          steps: [ws],
          settleMs: settleMs,
          userBlacklist: userBlacklist,
          isCancelled: isCancelled
        }
      );

      if (singleOutcome.status !== 'COMPLETED') {
        const allowReplan = singleOutcome.status === 'ABORTED_REPLAN' && singleOutcome.reason !== 'cancelled_by_user';
        return {
          ok: false,
          skillUsed: skill.name,
          executedSteps: completed,
          fallbackToReplan: allowReplan,
          latestSnapshot: singleOutcome.latestSnapshot,
          reason: singleOutcome.reason
        };
      }
      currentSnap = singleOutcome.latestSnapshot;
      completed++;
    }

    return {
      ok: true,
      skillUsed: skill.name,
      executedSteps: completed,
      fallbackToReplan: false,
      latestSnapshot: currentSnap,
      reason: 'replay_completed'
    };
  }
}
