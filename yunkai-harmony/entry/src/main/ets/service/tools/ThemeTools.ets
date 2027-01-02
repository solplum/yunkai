import { common } from '@kit.AbilityKit';
import { AgentTool } from './AgentTool';
import { ConfigStore, CustomThemesUpdateResult } from '../../store/ConfigStore';
import { THEME_ID_DEFAULT, THEME_LABEL_BASE, THEME_LABEL_DARK, THEME_LABEL_LIGHT } from '../../theme/Schemes';
import {
  DerivedThemeResult,
  MAX_THEME_JSON_BYTES,
  ThemeParseResult,
  ThemeSpec,
  ThemeUpsertResult,
  deriveSkinScheme,
  findCustomTheme,
  normalizeThemeSlug,
  parseCustomThemesList,
  parseThemeSpec,
  removeCustomTheme,
  upsertCustomTheme
} from '../../theme/ThemeSpec';
import { applySkinAndTheme, applySkinTokens, effectiveDark } from '../../common/ThemeMode';

interface BuiltinThemeInfo {
  id: string;
  label: string;
  lightLabel: string;
  darkLabel: string;
}

interface ThemeSummaryItem {
  id: string;
  label: string;
  mode: string;
  description: string;
  primary: string;
  background: string;
  active: boolean;
}

interface ListThemesPayload {
  themeMode: string;
  activeThemeId: string;
  builtin: BuiltinThemeInfo;
  customThemes: ThemeSummaryItem[];
}

interface SaveRepairsPayload {
  light: string[];
  dark: string[];
}

interface SaveThemePayload {
  saved: boolean;
  applied: boolean;
  activeThemeId: string;
  id: string;
  label: string;
  lightAccent: string;
  lightPaper: string;
  darkAccent: string;
  darkPaper: string;
  repairs: SaveRepairsPayload;
}

interface ApplyThemePayload {
  applied: boolean;
  activeThemeId: string;
}

interface DeleteThemePayload {
  deleted: boolean;
  id: string;
  activeThemeId: string;
  resetToDefault: boolean;
  remainingCount: number;
}

interface ResetThemePayload {
  reset: boolean;
  activeThemeId: string;
}

interface ThemeErrorPayload {
  error: string;
}

function themeErr(msg: string): string {
  const payload: ThemeErrorPayload = { error: msg };
  return JSON.stringify(payload);
}

function tryApplyLive(ctx: common.Context, themeMode: string, activeThemeId: string, customJson: string): void {
  try {
    applySkinAndTheme(ctx, themeMode, activeThemeId, customJson);
  } catch (_e) {
    try {
      applySkinTokens(activeThemeId, effectiveDark(ctx, themeMode), customJson);
    } catch (_ignored) {
      // Headless test context may not have UIAbility window.
    }
  }
}

export class ThemeTools {
  static createAll(ctx: common.Context): AgentTool[] {
    const out: AgentTool[] = [];
    out.push(ThemeTools.buildListThemes(ctx));
    out.push(ThemeTools.buildSaveTheme(ctx));
    out.push(ThemeTools.buildApplyTheme(ctx));
    out.push(ThemeTools.buildDeleteTheme(ctx));
    out.push(ThemeTools.buildResetTheme(ctx));
    return out;
  }

  private static buildListThemes(ctx: common.Context): AgentTool {
    const tool = new AgentTool();
    tool.name = 'list_themes';
    tool.description = '列出内置极简基座（高级白/高级黑）、当前激活主题与所有已保存的自定义主题。';
    tool.parametersJson = '{"type":"object","properties":{}}';
    tool.execute = async (_argsJson: string): Promise<string> => {
      try {
        const themeMode: string = ConfigStore.getThemeModeSync(ctx);
        const activeThemeId: string = await ConfigStore.getActiveThemeId(ctx);
        const customJson: string = await ConfigStore.getCustomThemesJson(ctx);
        const list: ThemeSpec[] = parseCustomThemesList(customJson);
        const summaries: ThemeSummaryItem[] = [];
        for (let i: number = 0; i < list.length; i++) {
          const t: ThemeSpec = list[i];
          const item: ThemeSummaryItem = {
            id: t.id,
            label: t.label,
            mode: t.mode,
            description: t.description,
            primary: t.seeds.primary !== '' ? t.seeds.primary : t.overrides.accent,
            background: t.seeds.background !== '' ? t.seeds.background : t.overrides.paperBase,
            active: t.id === activeThemeId
          };
          summaries.push(item);
        }
        const builtinInfo: BuiltinThemeInfo = {
          id: THEME_ID_DEFAULT,
          label: THEME_LABEL_BASE,
          lightLabel: THEME_LABEL_LIGHT,
          darkLabel: THEME_LABEL_DARK
        };
        const payload: ListThemesPayload = {
          themeMode: themeMode,
          activeThemeId: activeThemeId,
          builtin: builtinInfo,
          customThemes: summaries
        };
        return JSON.stringify(payload);
      } catch (e) {
        return themeErr(`读取主题列表失败: ${(e as Error).message}`);
      }
    };
    return tool;
  }

  private static buildSaveTheme(ctx: common.Context): AgentTool {
    const tool = new AgentTool();
    tool.name = 'save_theme';
    tool.description = '校验并保存自定义主题（自动进行 WCAG 2.1 对比度护栏修复）。支持扁平种子字段或 theme_json 字符串；默认 apply=false，如需立即切换请显式传 apply=true。';
    tool.parametersJson = '{"type":"object","properties":{"id":{"type":"string"},"label":{"type":"string"},"mode":{"type":"string"},"description":{"type":"string"},"primary":{"type":"string"},"accent":{"type":"string"},"background":{"type":"string"},"surface":{"type":"string"},"text":{"type":"string"},"mutedText":{"type":"string"},"border":{"type":"string"},"ok":{"type":"string"},"warn":{"type":"string"},"error":{"type":"string"},"codeBg":{"type":"string"},"codeText":{"type":"string"},"inlineCodeText":{"type":"string"},"seeds":{"type":"object"},"overrides":{"type":"object"},"backgroundLayer":{"type":"object"},"theme_json":{"type":"string"},"apply":{"type":"boolean"}}}';
    tool.execute = async (argsJson: string): Promise<string> => {
      try {
        if (argsJson.length > MAX_THEME_JSON_BYTES) {
          return themeErr(`参数过大，超过 ${MAX_THEME_JSON_BYTES} 字节上限`);
        }
        const obj: Record<string, Object> = JSON.parse(argsJson) as Record<string, Object>;
        if (obj === null || typeof obj !== 'object' || Array.isArray(obj)) {
          return themeErr('参数必须是 JSON 对象');
        }
        const applyVal: Object | undefined = obj['apply'];
        const shouldApply: boolean = typeof applyVal === 'boolean' ? (applyVal as boolean) : false;
        const themeJsonVal: Object | undefined = obj['theme_json'];
        const rawSpec: string = (typeof themeJsonVal === 'string' && (themeJsonVal as string).trim() !== '')
          ? (themeJsonVal as string)
          : argsJson;

        const parsed: ThemeParseResult = parseThemeSpec(rawSpec);
        if (!parsed.ok || parsed.spec === null) {
          return themeErr(parsed.error !== '' ? parsed.error : '主题定义无效');
        }
        const spec: ThemeSpec = parsed.spec;
        const lightRes: DerivedThemeResult = deriveSkinScheme(spec, false);
        const darkRes: DerivedThemeResult = deriveSkinScheme(spec, true);

        let upsertError: string = '';
        const updateRes: CustomThemesUpdateResult = await ConfigStore.updateCustomThemes(
          ctx,
          (current: ThemeSpec[]): ThemeSpec[] => {
            const up: ThemeUpsertResult = upsertCustomTheme(current, spec);
            if (!up.ok) {
              upsertError = up.error;
              return current;
            }
            return up.list;
          }
        );
        if (upsertError !== '') {
          return themeErr(upsertError);
        }

        const themeMode: string = ConfigStore.getThemeModeSync(ctx);
        let activeId: string = updateRes.activeThemeId;
        if (shouldApply) {
          activeId = spec.id;
          await ConfigStore.setActiveThemeId(ctx, activeId);
          tryApplyLive(ctx, themeMode, activeId, updateRes.customThemesJson);
        } else if (activeId === spec.id) {
          tryApplyLive(ctx, themeMode, activeId, updateRes.customThemesJson);
        }

        const repairsPayload: SaveRepairsPayload = {
          light: lightRes.repairs,
          dark: darkRes.repairs
        };
        const savePayload: SaveThemePayload = {
          saved: true,
          applied: shouldApply,
          activeThemeId: activeId,
          id: spec.id,
          label: spec.label,
          lightAccent: lightRes.scheme.accent,
          lightPaper: lightRes.scheme.paperBase,
          darkAccent: darkRes.scheme.accent,
          darkPaper: darkRes.scheme.paperBase,
          repairs: repairsPayload
        };
        return JSON.stringify(savePayload);
      } catch (e) {
        return themeErr(`保存主题失败: ${(e as Error).message}`);
      }
    };
    return tool;
  }

  private static buildApplyTheme(ctx: common.Context): AgentTool {
    const tool = new AgentTool();
    tool.name = 'apply_theme';
    tool.description = '按 id 切换当前激活主题（传 default 可切回内置极简基座）。';
    tool.parametersJson = '{"type":"object","properties":{"id":{"type":"string","description":"主题 id，或 default"}},"required":["id"]}';
    tool.execute = async (argsJson: string): Promise<string> => {
      try {
        const obj: Record<string, Object> = JSON.parse(argsJson) as Record<string, Object>;
        const rawId: Object | undefined = obj['id'];
        if (typeof rawId !== 'string' || (rawId as string).trim() === '') {
          return themeErr('缺少有效的 id 参数');
        }
        const normId: string = normalizeThemeSlug(rawId as string);
        if (normId === '') {
          return themeErr('主题 id 格式无效');
        }
        const customJson: string = await ConfigStore.getCustomThemesJson(ctx);
        if (normId !== THEME_ID_DEFAULT) {
          const list: ThemeSpec[] = parseCustomThemesList(customJson);
          if (findCustomTheme(list, normId) === null) {
            return themeErr(`未找到主题「${normId}」`);
          }
        }
        await ConfigStore.setActiveThemeId(ctx, normId);
        const themeMode: string = ConfigStore.getThemeModeSync(ctx);
        tryApplyLive(ctx, themeMode, normId, customJson);
        const applyPayload: ApplyThemePayload = {
          applied: true,
          activeThemeId: normId
        };
        return JSON.stringify(applyPayload);
      } catch (e) {
        return themeErr(`切换主题失败: ${(e as Error).message}`);
      }
    };
    return tool;
  }

  private static buildDeleteTheme(ctx: common.Context): AgentTool {
    const tool = new AgentTool();
    tool.name = 'delete_theme';
    tool.description = '按 id 删除已保存的自定义主题；若为当前激活主题则自动回退至 default。';
    tool.parametersJson = '{"type":"object","properties":{"id":{"type":"string","description":"要删除的自定义主题 id"}},"required":["id"]}';
    tool.execute = async (argsJson: string): Promise<string> => {
      try {
        const obj: Record<string, Object> = JSON.parse(argsJson) as Record<string, Object>;
        const rawId: Object | undefined = obj['id'];
        if (typeof rawId !== 'string' || (rawId as string).trim() === '') {
          return themeErr('缺少有效的 id 参数');
        }
        const normId: string = normalizeThemeSlug(rawId as string);
        if (normId === '' || normId === THEME_ID_DEFAULT) {
          return themeErr('内置 default 主题不可删除');
        }
        let notFound: boolean = false;
        const updateRes: CustomThemesUpdateResult = await ConfigStore.updateCustomThemes(
          ctx,
          (current: ThemeSpec[]): ThemeSpec[] => {
            if (findCustomTheme(current, normId) === null) {
              notFound = true;
              return current;
            }
            return removeCustomTheme(current, normId);
          }
        );
        if (notFound) {
          return themeErr(`未找到主题「${normId}」`);
        }
        const themeMode: string = ConfigStore.getThemeModeSync(ctx);
        tryApplyLive(ctx, themeMode, updateRes.activeThemeId, updateRes.customThemesJson);
        const delPayload: DeleteThemePayload = {
          deleted: true,
          id: normId,
          activeThemeId: updateRes.activeThemeId,
          resetToDefault: updateRes.resetToDefault,
          remainingCount: updateRes.count
        };
        return JSON.stringify(delPayload);
      } catch (e) {
        return themeErr(`删除主题失败: ${(e as Error).message}`);
      }
    };
    return tool;
  }

  private static buildResetTheme(ctx: common.Context): AgentTool {
    const tool = new AgentTool();
    tool.name = 'reset_theme';
    tool.description = '将应用外观重置为内置「极简基座（高级白 / 高级黑）」。';
    tool.parametersJson = '{"type":"object","properties":{}}';
    tool.execute = async (_argsJson: string): Promise<string> => {
      try {
        const customJson: string = await ConfigStore.getCustomThemesJson(ctx);
        await ConfigStore.setActiveThemeId(ctx, THEME_ID_DEFAULT);
        const themeMode: string = ConfigStore.getThemeModeSync(ctx);
        tryApplyLive(ctx, themeMode, THEME_ID_DEFAULT, customJson);
        const resetPayload: ResetThemePayload = {
          reset: true,
          activeThemeId: THEME_ID_DEFAULT
        };
        return JSON.stringify(resetPayload);
      } catch (e) {
        return themeErr(`重置主题失败: ${(e as Error).message}`);
      }
    };
    return tool;
  }
}
