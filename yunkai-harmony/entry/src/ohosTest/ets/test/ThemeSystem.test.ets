import { describe, it, expect, beforeAll, afterAll } from '@ohos/hypium';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { common } from '@kit.AbilityKit';
import { ARCHITECTURAL_DARK, ARCHITECTURAL_LIGHT, THEME_ID_DEFAULT } from '../../../main/ets/theme/Schemes';
import {
  MAX_CUSTOM_THEMES,
  ThemeParseResult,
  ThemeSpec,
  contrastRatioHex,
  deriveSkinScheme,
  parseCustomThemesList,
  parseHexColor,
  parseThemeSpec,
  removeCustomTheme,
  stripJsonCommentsAndTrailingCommas,
  upsertCustomTheme
} from '../../../main/ets/theme/ThemeSpec';
import {
  MOTION_FULL,
  MOTION_REDUCED,
  MOTION_SYSTEM,
  resolveReducedMotion
} from '../../../main/ets/common/ThemeMode';
import { ConfigStore } from '../../../main/ets/store/ConfigStore';
import { SkillRepo } from '../../../main/ets/store/SkillRepo';
import { AgentLoop } from '../../../main/ets/service/AgentLoop';
import { AgentTool } from '../../../main/ets/service/tools/AgentTool';
import { ThemeTools } from '../../../main/ets/service/tools/ThemeTools';
import { parseMdBlocks } from '../../../main/ets/common/MarkdownLite';

interface TestBgLayer {
  kind: string;
  colorA: string;
  opacity: number;
}

interface TestRepairThemeInput {
  id: string;
  label: string;
  primary: string;
  background: string;
  surface: string;
  text: string;
  backgroundLayer: TestBgLayer;
}

interface TestCapThemeInput {
  id: string;
  label: string;
  primary: string;
}

interface TestSaveThemeArgs {
  id: string;
  label: string;
  primary: string;
  background: string;
  apply: boolean;
}

interface TestIdArgs {
  id: string;
}

function appCtx(): common.Context {
  return AbilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

function findTool(tools: AgentTool[], name: string): AgentTool {
  for (let i: number = 0; i < tools.length; i++) {
    if (tools[i].name === name) {
      return tools[i];
    }
  }
  throw new Error('Missing tool: ' + name);
}

export default function themeSystemTest(): void {
  describe('themeSystemTest', () => {
    let origThemeMode: string = 'system';
    let origActiveThemeId: string = THEME_ID_DEFAULT;
    let origCustomThemesJson: string = '[]';
    let origReduceMotion: string = MOTION_SYSTEM;

    beforeAll(async () => {
      const ctx = appCtx();
      origThemeMode = ConfigStore.getThemeModeSync(ctx);
      origActiveThemeId = await ConfigStore.getActiveThemeId(ctx);
      origCustomThemesJson = await ConfigStore.getCustomThemesJson(ctx);
      origReduceMotion = await ConfigStore.getReduceMotion(ctx);
    });

    afterAll(async () => {
      const ctx = appCtx();
      const cleaned = parseCustomThemesList(origCustomThemesJson).filter(
        (t: ThemeSpec): boolean => !t.id.startsWith('test-')
      );
      await ConfigStore.setCustomThemesJson(ctx, JSON.stringify(cleaned));
      await ConfigStore.setThemeMode(ctx, origThemeMode);
      await ConfigStore.setActiveThemeId(ctx, origActiveThemeId);
      await ConfigStore.setReduceMotion(ctx, origReduceMotion);
    });

    it('architectural_base_wcag_aa_contrast', 0, () => {
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.textHi, ARCHITECTURAL_LIGHT.paperBase) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.textHi, ARCHITECTURAL_LIGHT.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.textMid, ARCHITECTURAL_LIGHT.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.textLow, ARCHITECTURAL_LIGHT.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.onAccent, ARCHITECTURAL_LIGHT.accent) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.onBubbleUser, ARCHITECTURAL_LIGHT.bubbleUser) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.codeText, ARCHITECTURAL_LIGHT.codeBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.okAccent, ARCHITECTURAL_LIGHT.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.warnAccent, ARCHITECTURAL_LIGHT.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_LIGHT.errorAccent, ARCHITECTURAL_LIGHT.glassBg) >= 4.5).assertTrue();

      expect(contrastRatioHex(ARCHITECTURAL_DARK.textHi, ARCHITECTURAL_DARK.paperBase) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.textHi, ARCHITECTURAL_DARK.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.textMid, ARCHITECTURAL_DARK.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.textLow, ARCHITECTURAL_DARK.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.onAccent, ARCHITECTURAL_DARK.accent) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.onBubbleUser, ARCHITECTURAL_DARK.bubbleUser) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.codeText, ARCHITECTURAL_DARK.codeBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.okAccent, ARCHITECTURAL_DARK.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.warnAccent, ARCHITECTURAL_DARK.glassBg) >= 4.5).assertTrue();
      expect(contrastRatioHex(ARCHITECTURAL_DARK.errorAccent, ARCHITECTURAL_DARK.glassBg) >= 4.5).assertTrue();
    });

    it('themespec_jsonc_reserved_and_hex_guardrails', 0, () => {
      expect(parseHexColor('#0F8') !== null).assertTrue();
      expect(parseHexColor('#18181B') !== null).assertTrue();
      expect(parseHexColor('#8018181B') !== null).assertTrue();
      expect(parseHexColor('not-a-color') === null).assertTrue();

      const jsonc: string = '{\n' +
        '  // line comment\n' +
        '  "id": "test-celadon",\n' +
        '  "label": "雾灰青釉",\n' +
        '  /* block comment */\n' +
        '  "seeds": { "primary": "#3B7A75", "background": "#F4F6F5", },\n' +
        '  "overrides": { "ok": "#15803D", },\n' +
        '  "backgroundLayer": { "kind": "ambient_glow", "colorA": "#3B7A75", "opacity": 0.9, },\n' +
        '  "unknownExtra": 123,\n' +
        '}';
      const cleaned = stripJsonCommentsAndTrailingCommas(jsonc);
      expect(cleaned.includes('//')).assertFalse();
      const parsed: ThemeParseResult = parseThemeSpec(jsonc);
      expect(parsed.ok).assertTrue();
      expect(parsed.spec !== null).assertTrue();
      if (parsed.spec !== null) {
        expect(parsed.spec.id).assertEqual('test-celadon');
        expect(parsed.spec.backgroundLayer.opacity <= 0.22).assertTrue();
      }

      expect(parseThemeSpec('{"id":"default","label":"自定义"}').ok).assertFalse();
      expect(parseThemeSpec('{"id":"test-r1","label":"默认"}').ok).assertFalse();
      expect(parseThemeSpec('{"id":"test-r2","label":"极简基座"}').ok).assertFalse();
      expect(parseThemeSpec('{"id":"test-r3","label":"高级白"}').ok).assertFalse();
      expect(parseThemeSpec('{"id":"test-r4","label":"高级黑"}').ok).assertFalse();
      expect(parseThemeSpec('{"id":"test-r5","label":"Default Light"}').ok).assertFalse();
      expect(parseThemeSpec('{"id":"test-r6","label":"Default Dark"}').ok).assertFalse();
    });

    it('themespec_wcag_auto_repair_light_and_dark', 0, () => {
      const bgLayer: TestBgLayer = { kind: 'subtle_gradient', colorA: '#336699', opacity: 0.95 };
      const repairInput: TestRepairThemeInput = {
        id: 'test-repair',
        label: '修复测试',
        primary: '#FAFAFA',
        background: '#111111',
        surface: '#1A1A1A',
        text: '#222222',
        backgroundLayer: bgLayer
      };
      const badJson = JSON.stringify(repairInput);
      const parsed = parseThemeSpec(badJson);
      expect(parsed.ok).assertTrue();
      if (parsed.spec !== null) {
        const light = deriveSkinScheme(parsed.spec, false);
        expect(light.ok).assertTrue();
        expect(light.repairs.length > 0).assertTrue();
        expect(contrastRatioHex(light.scheme.textHi, light.scheme.paperBase) >= 4.5).assertTrue();
        expect(contrastRatioHex(light.scheme.textHi, light.scheme.glassBg) >= 4.5).assertTrue();
        expect(contrastRatioHex(light.scheme.textMid, light.scheme.glassBg) >= 4.5).assertTrue();
        expect(contrastRatioHex(light.scheme.onAccent, light.scheme.accent) >= 4.5).assertTrue();
        expect(contrastRatioHex(light.scheme.onBubbleUser, light.scheme.bubbleUser) >= 4.5).assertTrue();
        expect(light.scheme.bgLayerOpacity <= 0.35).assertTrue();

        const dark = deriveSkinScheme(parsed.spec, true);
        expect(dark.ok).assertTrue();
        expect(contrastRatioHex(dark.scheme.textHi, dark.scheme.paperBase) >= 4.5).assertTrue();
        expect(contrastRatioHex(dark.scheme.textMid, dark.scheme.glassBg) >= 4.5).assertTrue();
        expect(contrastRatioHex(dark.scheme.onAccent, dark.scheme.accent) >= 4.5).assertTrue();
      }
    });

    it('configstore_persistence_cap_and_active_delete_fallback', 0, async () => {
      const ctx = appCtx();
      let list: ThemeSpec[] = [];
      for (let i: number = 0; i < MAX_CUSTOM_THEMES + 5; i++) {
        const capItem: TestCapThemeInput = { id: `test-cap-${i}`, label: `Cap ${i}`, primary: '#2563EB' };
        const p = parseThemeSpec(JSON.stringify(capItem));
        if (p.ok && p.spec !== null) {
          list = upsertCustomTheme(list, p.spec);
        }
      }
      expect(list.length).assertEqual(MAX_CUSTOM_THEMES);

      const savedJson = await ConfigStore.setCustomThemesJson(ctx, JSON.stringify(list));
      const readBack = parseCustomThemesList(savedJson);
      expect(readBack.length).assertEqual(MAX_CUSTOM_THEMES);

      const lastId = readBack[readBack.length - 1].id;
      await ConfigStore.setActiveThemeId(ctx, lastId);
      expect(await ConfigStore.getActiveThemeId(ctx)).assertEqual(lastId);

      // Deleting active theme falls back to default
      const reduced = removeCustomTheme(readBack, lastId);
      await ConfigStore.setCustomThemesJson(ctx, JSON.stringify(reduced));
      expect(await ConfigStore.getActiveThemeId(ctx)).assertEqual(THEME_ID_DEFAULT);

      const extScheme = await ConfigStore.syncAppearanceForExtensionFresh(ctx as common.ExtensionContext);
      expect(extScheme.themeId).assertEqual(THEME_ID_DEFAULT);
    });

    it('skill_theme_seeded_and_not_canvas', 0, async () => {
      const ctx = appCtx();
      await SkillRepo.seedBuiltins(ctx);
      await SkillRepo.seedBuiltins(ctx);
      const skill = await SkillRepo.getByName(ctx, 'theme');
      expect(skill !== null).assertTrue();
      if (skill !== null) {
        expect(skill.builtin).assertTrue();
        expect(AgentLoop.isCanvasSkill(skill)).assertFalse();
      }
    });

    it('theme_tools_full_lifecycle_and_error_handling', 0, async () => {
      const ctx = appCtx();
      const tools = ThemeTools.createAll(ctx);
      expect(tools.length).assertEqual(5);

      const listTool = findTool(tools, 'list_themes');
      const saveTool = findTool(tools, 'save_theme');
      const applyTool = findTool(tools, 'apply_theme');
      const deleteTool = findTool(tools, 'delete_theme');
      const resetTool = findTool(tools, 'reset_theme');

      const badSave = await saveTool.execute('{not valid json');
      expect(badSave.includes('"error"')).assertTrue();

      const saveArgs: TestSaveThemeArgs = {
        id: 'test-ink-jade',
        label: '松墨青玉',
        primary: '#2F6F62',
        background: '#F5F7F6',
        apply: true
      };
      const saveResRaw = await saveTool.execute(JSON.stringify(saveArgs));
      const saveRes = JSON.parse(saveResRaw) as Record<string, Object>;
      expect(saveRes['saved'] === true).assertTrue();
      expect(saveRes['applied'] === true).assertTrue();
      expect(saveRes['activeThemeId']).assertEqual('test-ink-jade');

      const listRes = JSON.parse(await listTool.execute('{}')) as Record<string, Object>;
      expect(listRes['activeThemeId']).assertEqual('test-ink-jade');

      const resetRes = JSON.parse(await resetTool.execute('{}')) as Record<string, Object>;
      expect(resetRes['activeThemeId']).assertEqual(THEME_ID_DEFAULT);

      const idArgs: TestIdArgs = { id: 'test-ink-jade' };
      const applyRes = JSON.parse(await applyTool.execute(JSON.stringify(idArgs))) as Record<string, Object>;
      expect(applyRes['applied'] === true).assertTrue();

      const delRes = JSON.parse(await deleteTool.execute(JSON.stringify(idArgs))) as Record<string, Object>;
      expect(delRes['deleted'] === true).assertTrue();
      expect(delRes['activeThemeId']).assertEqual(THEME_ID_DEFAULT);
    });

    it('reduced_motion_and_markdown_fenced_blocks', 0, () => {
      expect(resolveReducedMotion(MOTION_SYSTEM, true)).assertTrue();
      expect(resolveReducedMotion(MOTION_SYSTEM, false)).assertFalse();
      expect(resolveReducedMotion(MOTION_FULL, true)).assertFalse();
      expect(resolveReducedMotion(MOTION_REDUCED, false)).assertTrue();

      const blocks = parseMdBlocks('标题\n```ts\nconst x = 1;\n```\n正文');
      expect(blocks.length).assertEqual(3);
      expect(blocks[1].kind).assertEqual('code');
      expect(blocks[1].lang).assertEqual('ts');
      expect(blocks[1].body).assertEqual('const x = 1;');
    });
  });
}
