import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { accessibility } from '@kit.AccessibilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SkinScheme, THEME_ID_DEFAULT, schemeForBase } from '../theme/Schemes';
import {
  DerivedThemeResult,
  ThemeSpec,
  findCustomTheme,
  parseCustomThemesList,
  deriveSkinScheme
} from '../theme/ThemeSpec';

export const THEME_SYSTEM: string = 'system';
export const THEME_LIGHT: string = 'light';
export const THEME_DARK: string = 'dark';

export const MOTION_SYSTEM: string = 'system';
export const MOTION_FULL: string = 'full';
export const MOTION_REDUCED: string = 'reduced';

// Configuration.colorMode DARK=0 / LIGHT=1 (inverted vs ArkUI ColorMode LIGHT=0 / DARK=1)
export function configIsDark(cm: ConfigurationConstant.ColorMode | undefined): boolean {
  return cm === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
}

export function effectiveDark(ctx: common.Context, mode: string): boolean {
  if (mode === THEME_DARK) { return true; }
  if (mode === THEME_LIGHT) { return false; }
  const uiCtx: common.UIAbilityContext = ctx as common.UIAbilityContext;
  if (uiCtx.config !== undefined) {
    return configIsDark(uiCtx.config.colorMode);
  }
  return false;
}

export function sanitizeReduceMotion(raw: string): string {
  if (raw === MOTION_FULL || raw === MOTION_REDUCED) {
    return raw;
  }
  return MOTION_SYSTEM;
}

export function resolveReducedMotion(mode: string, systemReduced: boolean = false): boolean {
  if (mode === MOTION_REDUCED) { return true; }
  if (mode === MOTION_FULL) { return false; }
  return systemReduced;
}

export function readSystemReducedMotion(): boolean {
  try {
    return accessibility.isAnimationReduceEnabledSync();
  } catch (_e) {
    return false;
  }
}

export function applyReducedMotion(mode: string, systemReduced?: boolean): boolean {
  const clean: string = sanitizeReduceMotion(mode);
  const sysVal: boolean = systemReduced === undefined ? readSystemReducedMotion() : systemReduced;
  const active: boolean = resolveReducedMotion(clean, sysVal);
  AppStorage.setOrCreate('reduceMotion', clean);
  AppStorage.setOrCreate('reducedMotionActive', active);
  return active;
}

export function isReducedMotionActive(): boolean {
  return AppStorage.get<boolean>('reducedMotionActive') === true;
}

export function resolveScheme(activeThemeId: string, isDark: boolean, customThemesJson: string = '[]'): SkinScheme {
  const id: string = activeThemeId.trim() === '' ? THEME_ID_DEFAULT : activeThemeId.trim();
  if (id === THEME_ID_DEFAULT) {
    return schemeForBase(isDark);
  }
  const list: ThemeSpec[] = parseCustomThemesList(customThemesJson);
  const found: ThemeSpec | null = findCustomTheme(list, id);
  if (found === null) {
    return schemeForBase(isDark);
  }
  const derived: DerivedThemeResult = deriveSkinScheme(found, isDark);
  return derived.ok ? derived.scheme : schemeForBase(isDark);
}

// Updates ONLY scheme tokens in AppStorage (NEVER calls setColorMode). Safe in onConfigurationUpdate.
export function applySkinTokens(activeThemeId: string, isDark: boolean, customThemesJson?: string): SkinScheme {
  const json: string = customThemesJson !== undefined
    ? customThemesJson
    : (AppStorage.get<string>('customThemesJson') ?? '[]');
  const resolved: SkinScheme = resolveScheme(activeThemeId, isDark, json);
  AppStorage.setOrCreate('activeThemeId', resolved.themeId);
  AppStorage.setOrCreate('customThemesJson', json);
  AppStorage.setOrCreate('scheme', resolved);
  return resolved;
}

export function applyThemeMode(ctx: common.Context, mode: string): void {
  const cm: ConfigurationConstant.ColorMode =
    mode === THEME_DARK ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
      : mode === THEME_LIGHT ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
        : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  try {
    const appCtx: common.ApplicationContext = ctx.getApplicationContext();
    if (appCtx !== undefined && typeof appCtx.setColorMode === 'function') {
      appCtx.setColorMode(cm);
    }
  } catch (e) {
    hilog.error(0x0000, 'yunkai', 'setColorMode failed: %{public}s', JSON.stringify(e));
  }
  AppStorage.setOrCreate('themeMode', mode);
  AppStorage.setOrCreate('colorMode', effectiveDark(ctx, mode) ? ColorMode.DARK : ColorMode.LIGHT);
}

// Single entry point for applying theme mode + custom theme + AppStorage tokens.
export function applySkinAndTheme(
  ctx: common.Context,
  mode: string,
  activeThemeId: string,
  customThemesJson?: string,
  sysDark?: boolean
): SkinScheme {
  applyThemeMode(ctx, mode);
  const dark: boolean = sysDark === undefined ? effectiveDark(ctx, mode) : sysDark;
  return applySkinTokens(activeThemeId, dark, customThemesJson);
}

export function showFluentToast(message: string): void {
  const prev: number | undefined = AppStorage.get<number>('fluentToastSeq');
  AppStorage.setOrCreate('fluentToastMsg', message);
  AppStorage.setOrCreate('fluentToastSeq', (prev === undefined ? 0 : prev) + 1);
}
