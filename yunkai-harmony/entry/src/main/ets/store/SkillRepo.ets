// 技能仓库：skills 表增删查（含 v4 状态/来源/目标包/复放规格）+ 首启幂等播种内置技能
import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { Db } from './Db';
import { AgentSkill } from '../model/Types';

const SKILL_COLS: string[] = [
  'id', 'name', 'description', 'content', 'builtin',
  'status', 'source', 'target_bundle', 'replay_spec_json'
];

export class SkillRepo {
  static async list(ctx: common.Context): Promise<AgentSkill[]> {
    const store = await Db.get(ctx);
    const predicates = new relationalStore.RdbPredicates('skills');
    predicates.orderByAsc('id');
    const rs = await store.query(predicates, SKILL_COLS);
    const out: AgentSkill[] = [];
    try {
      while (rs.goToNextRow()) {
        out.push(SkillRepo.fromRow(rs));
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async listActive(ctx: common.Context): Promise<AgentSkill[]> {
    const store = await Db.get(ctx);
    const predicates = new relationalStore.RdbPredicates('skills');
    predicates.equalTo('status', 'active');
    predicates.orderByAsc('id');
    const rs = await store.query(predicates, SKILL_COLS);
    const out: AgentSkill[] = [];
    try {
      while (rs.goToNextRow()) {
        out.push(SkillRepo.fromRow(rs));
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async getByName(ctx: common.Context, name: string): Promise<AgentSkill | null> {
    const store = await Db.get(ctx);
    const predicates = new relationalStore.RdbPredicates('skills');
    predicates.equalTo('name', name);
    const rs = await store.query(predicates, SKILL_COLS);
    let out: AgentSkill | null = null;
    try {
      if (rs.goToNextRow()) {
        out = SkillRepo.fromRow(rs);
      }
    } finally {
      rs.close();
    }
    return out;
  }

  static async insert(ctx: common.Context, name: string, description: string,
    content: string, builtin: boolean): Promise<number> {
    return await SkillRepo.insertWithMeta(
      ctx,
      name,
      description,
      content,
      builtin,
      'active',
      builtin ? 'builtin' : 'manual',
      '',
      ''
    );
  }

  static async insertWithMeta(
    ctx: common.Context,
    name: string,
    description: string,
    content: string,
    builtin: boolean,
    status: string,
    source: string,
    targetBundle: string,
    replaySpecJson: string
  ): Promise<number> {
    const store = await Db.get(ctx);
    const bucket: relationalStore.ValuesBucket = {
      'name': name,
      'description': description,
      'content': content,
      'builtin': builtin ? 1 : 0,
      'status': status !== '' ? status : 'active',
      'source': source !== '' ? source : (builtin ? 'builtin' : 'manual'),
      'target_bundle': targetBundle,
      'replay_spec_json': replaySpecJson
    };
    try {
      return await store.insert('skills', bucket);
    } catch (_err) {
      return -1;
    }
  }

  static async updateStatus(ctx: common.Context, id: number, status: string): Promise<void> {
    const store = await Db.get(ctx);
    const bucket: relationalStore.ValuesBucket = { 'status': status };
    const predicates = new relationalStore.RdbPredicates('skills');
    predicates.equalTo('id', id);
    await store.update(bucket, predicates);
  }

  static async remove(ctx: common.Context, id: number): Promise<void> {
    const store = await Db.get(ctx);
    const predicates = new relationalStore.RdbPredicates('skills');
    predicates.equalTo('id', id);
    await store.delete(predicates);
  }

  static async seedBuiltins(ctx: common.Context): Promise<void> {
    await SkillRepo.seedOne(ctx, 'skill_eli5.md', 'eli5');
    await SkillRepo.seedOne(ctx, 'skill_goutoujunshi.md', '狗头军师');
    await SkillRepo.seedOne(ctx, 'skill_theme.md', 'theme');
  }

  private static async seedOne(ctx: common.Context, rawFile: string,
    expectedName: string): Promise<void> {
    const raw: Uint8Array = await ctx.resourceManager.getRawFileContent(rawFile);
    const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
    const skill = SkillRepo.parseMarkdown(text);
    const existing = await SkillRepo.getByName(ctx, expectedName);
    if (existing !== null) {
      if (existing.builtin && (existing.content !== skill.content || existing.description !== skill.description)) {
        const store = await Db.get(ctx);
        const bucket: relationalStore.ValuesBucket = {
          'description': skill.description,
          'content': skill.content
        };
        const predicates = new relationalStore.RdbPredicates('skills');
        predicates.equalTo('id', existing.id);
        await store.update(bucket, predicates);
      }
      return;
    }
    await SkillRepo.insert(ctx, skill.name, skill.description, skill.content, true);
  }

  static parseMarkdown(text: string): AgentSkill {
    const skill = new AgentSkill();
    const lines: string[] = text.trim().split('\n');
    let bodyStart = 0;
    if (lines.length > 1 && lines[0].trim() === '---') {
      let close = -1;
      for (let i = 1; i < lines.length; i++) {
        if (lines[i].trim() === '---') {
          close = i;
          break;
        }
        if (lines[i].startsWith('name:')) {
          skill.name = lines[i].substring(5).trim();
        } else if (lines[i].startsWith('description:')) {
          skill.description = lines[i].substring(12).trim();
        }
      }
      if (close > 0) {
        bodyStart = close + 1;
      }
    }
    skill.content = lines.slice(bodyStart).join('\n').trim();
    return skill;
  }

  private static fromRow(rs: relationalStore.ResultSet): AgentSkill {
    const s = new AgentSkill();
    s.id = rs.getLong(rs.getColumnIndex('id'));
    s.name = rs.getString(rs.getColumnIndex('name'));
    s.description = rs.getString(rs.getColumnIndex('description'));
    s.content = rs.getString(rs.getColumnIndex('content'));
    s.builtin = rs.getLong(rs.getColumnIndex('builtin')) === 1;
    const statusIdx = rs.getColumnIndex('status');
    const sourceIdx = rs.getColumnIndex('source');
    const bundleIdx = rs.getColumnIndex('target_bundle');
    const specIdx = rs.getColumnIndex('replay_spec_json');
    s.status = statusIdx >= 0 ? (rs.getString(statusIdx) ?? 'active') : 'active';
    s.source = sourceIdx >= 0 ? (rs.getString(sourceIdx) ?? 'manual') : 'manual';
    s.targetBundle = bundleIdx >= 0 ? (rs.getString(bundleIdx) ?? '') : '';
    s.replaySpecJson = specIdx >= 0 ? (rs.getString(specIdx) ?? '') : '';
    return s;
  }
}
