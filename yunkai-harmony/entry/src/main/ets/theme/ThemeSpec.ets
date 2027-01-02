import { SkinScheme, THEME_ID_DEFAULT, schemeForBase } from './Schemes';

export const MAX_CUSTOM_THEMES: number = 32;
export const MAX_THEME_ID_LEN: number = 48;
export const RESERVED_THEME_ID: string = 'default';
export const RESERVED_THEME_LABELS: string[] = [
  'default',
  '默认',
  '极简基座',
  '高级白',
  '高级黑',
  'default light',
  'default dark'
];

export const BG_LAYER_NONE: string = 'none';
export const BG_LAYER_SUBTLE_GRADIENT: string = 'subtle_gradient';
export const BG_LAYER_AMBIENT_GLOW: string = 'ambient_glow';

const SLUG_RE: RegExp = /^[a-z0-9][a-z0-9_-]{0,47}$/;
const HEX3_RE: RegExp = /^#([0-9a-fA-F]{3})$/;
const HEX6_RE: RegExp = /^#([0-9a-fA-F]{6})$/;
const HEX8_RE: RegExp = /^#([0-9a-fA-F]{8})$/;

export class RgbColor {
  public r: number = 0;
  public g: number = 0;
  public b: number = 0;
  public a: number = 255;

  constructor(r: number, g: number, b: number, a: number = 255) {
    this.r = Math.max(0, Math.min(255, Math.round(r)));
    this.g = Math.max(0, Math.min(255, Math.round(g)));
    this.b = Math.max(0, Math.min(255, Math.round(b)));
    this.a = Math.max(0, Math.min(255, Math.round(a)));
  }
}

export class ThemeSeeds {
  public background: string = '';
  public surface: string = '';
  public primary: string = '';
  public secondary: string = '';
  public text: string = '';
  public mutedText: string = '';
  public border: string = '';
  public ok: string = '';
  public warn: string = '';
  public error: string = '';
  public codeBg: string = '';
  public codeText: string = '';
  public inlineCodeText: string = '';
}

export class ThemeOverrides {
  public paperBase: string = '';
  public glassBg: string = '';
  public glassBgStrong: string = '';
  public glassRail: string = '';
  public glassBorder: string = '';
  public glassBorderTop: string = '';
  public glassBorderSubtle: string = '';
  public textHi: string = '';
  public textMid: string = '';
  public textLow: string = '';
  public accent: string = '';
  public onAccent: string = '';
  public accentSoft: string = '';
  public bubbleUser: string = '';
  public bubbleUserTop: string = '';
  public onBubbleUser: string = '';
  public codeBg: string = '';
  public codeText: string = '';
  public inlineCodeText: string = '';
  public okAccent: string = '';
  public warnAccent: string = '';
  public errorAccent: string = '';
}

export class ThemeBackgroundLayer {
  public kind: string = 'none';
  public colorA: string = '';
  public colorB: string = '';
  public opacity: number = 0;
}

export class ThemeSpec {
  public id: string = '';
  public label: string = '';
  public mode: string = 'both';
  public description: string = '';
  public seeds: ThemeSeeds = new ThemeSeeds();
  public overrides: ThemeOverrides = new ThemeOverrides();
  public backgroundLayer: ThemeBackgroundLayer = new ThemeBackgroundLayer();
}

export class DerivedThemeResult {
  public ok: boolean = false;
  public error: string = '';
  public scheme: SkinScheme = new SkinScheme();
  public repairs: string[] = [];
}

export class ThemeParseResult {
  public ok: boolean = false;
  public error: string = '';
  public spec: ThemeSpec | null = null;
}

function byteToHex(v: number): string {
  const clamped: number = Math.max(0, Math.min(255, Math.round(v)));
  const h: string = clamped.toString(16).toUpperCase();
  return h.length < 2 ? '0' + h : h;
}

export function rgbToHex(c: RgbColor): string {
  return '#' + byteToHex(c.r) + byteToHex(c.g) + byteToHex(c.b);
}

export function rgbToArgbHex(c: RgbColor, alphaByte: number): string {
  return '#' + byteToHex(alphaByte) + byteToHex(c.r) + byteToHex(c.g) + byteToHex(c.b);
}

export function parseHexColor(raw: string): RgbColor | null {
  const t: string = raw.trim();
  if (t === '') { return null; }
  const m3: RegExpMatchArray | null = t.match(HEX3_RE);
  if (m3 !== null) {
    const s: string = m3[1];
    return new RgbColor(
      parseInt(s[0] + s[0], 16),
      parseInt(s[1] + s[1], 16),
      parseInt(s[2] + s[2], 16),
      255
    );
  }
  const m6: RegExpMatchArray | null = t.match(HEX6_RE);
  if (m6 !== null) {
    const s: string = m6[1];
    return new RgbColor(
      parseInt(s.substring(0, 2), 16),
      parseInt(s.substring(2, 4), 16),
      parseInt(s.substring(4, 6), 16),
      255
    );
  }
  const m8: RegExpMatchArray | null = t.match(HEX8_RE);
  if (m8 !== null) {
    const s: string = m8[1];
    return new RgbColor(
      parseInt(s.substring(2, 4), 16),
      parseInt(s.substring(4, 6), 16),
      parseInt(s.substring(6, 8), 16),
      parseInt(s.substring(0, 2), 16)
    );
  }
  return null;
}

function srgbToLinear(c: number): number {
  const norm: number = Math.max(0, Math.min(1, c / 255));
  return norm <= 0.03928 ? norm / 12.92 : Math.pow((norm + 0.055) / 1.055, 2.4);
}

export function relativeLuminance(c: RgbColor): number {
  return 0.2126 * srgbToLinear(c.r) + 0.7152 * srgbToLinear(c.g) + 0.0722 * srgbToLinear(c.b);
}

export function contrastRatio(a: RgbColor, b: RgbColor): number {
  const la: number = relativeLuminance(a);
  const lb: number = relativeLuminance(b);
  const hi: number = Math.max(la, lb);
  const lo: number = Math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

export function contrastRatioHex(hexA: string, hexB: string): number {
  const a: RgbColor | null = parseHexColor(hexA);
  const b: RgbColor | null = parseHexColor(hexB);
  if (a === null || b === null) { return 0; }
  return contrastRatio(a, b);
}

export function mixRgb(a: RgbColor, b: RgbColor, t: number): RgbColor {
  const k: number = Math.max(0, Math.min(1, t));
  return new RgbColor(
    a.r * k + b.r * (1 - k),
    a.g * k + b.g * (1 - k),
    a.b * k + b.b * (1 - k),
    255
  );
}

function shiftToward(color: RgbColor, target: RgbColor, step: number): RgbColor {
  return mixRgb(target, color, step);
}

function ensureMinLuminance(color: RgbColor, minL: number, repairs: string[], tag: string): RgbColor {
  if (relativeLuminance(color) >= minL) { return color; }
  const white: RgbColor = new RgbColor(255, 255, 255);
  let cur: RgbColor = color;
  for (let i: number = 1; i <= 40; i++) {
    cur = mixRgb(white, color, i / 40);
    if (relativeLuminance(cur) >= minL) {
      repairs.push(`${tag}_lifted`);
      return cur;
    }
  }
  repairs.push(`${tag}_lifted`);
  return new RgbColor(250, 250, 250);
}

function ensureMaxLuminance(color: RgbColor, maxL: number, repairs: string[], tag: string): RgbColor {
  if (relativeLuminance(color) <= maxL) { return color; }
  const black: RgbColor = new RgbColor(11, 11, 13);
  let cur: RgbColor = color;
  for (let i: number = 1; i <= 40; i++) {
    cur = mixRgb(black, color, i / 40);
    if (relativeLuminance(cur) <= maxL) {
      repairs.push(`${tag}_darkened`);
      return cur;
    }
  }
  repairs.push(`${tag}_darkened`);
  return black;
}

function ensureContrastAgainst(
  fg: RgbColor,
  bgA: RgbColor,
  bgB: RgbColor,
  minRatio: number,
  preferLight: boolean,
  repairs: string[],
  tag: string
): RgbColor {
  if (contrastRatio(fg, bgA) >= minRatio && contrastRatio(fg, bgB) >= minRatio) {
    return fg;
  }
  const primaryTarget: RgbColor = preferLight ? new RgbColor(250, 250, 250) : new RgbColor(16, 16, 20);
  const altTarget: RgbColor = preferLight ? new RgbColor(16, 16, 20) : new RgbColor(250, 250, 250);
  for (let i: number = 1; i <= 40; i++) {
    const cand: RgbColor = shiftToward(fg, primaryTarget, i / 40);
    if (contrastRatio(cand, bgA) >= minRatio && contrastRatio(cand, bgB) >= minRatio) {
      repairs.push(`${tag}_contrast`);
      return cand;
    }
  }
  for (let i: number = 1; i <= 40; i++) {
    const cand: RgbColor = shiftToward(fg, altTarget, i / 40);
    if (contrastRatio(cand, bgA) >= minRatio && contrastRatio(cand, bgB) >= minRatio) {
      repairs.push(`${tag}_contrast_flip`);
      return cand;
    }
  }
  repairs.push(`${tag}_contrast_fallback`);
  const cPrimary: number = Math.min(contrastRatio(primaryTarget, bgA), contrastRatio(primaryTarget, bgB));
  const cAlt: number = Math.min(contrastRatio(altTarget, bgA), contrastRatio(altTarget, bgB));
  return cPrimary >= cAlt ? primaryTarget : altTarget;
}

function pickBestOnColor(bg: RgbColor, candidate: RgbColor | null, minRatio: number, repairs: string[], tag: string): RgbColor {
  const lightInk: RgbColor = new RgbColor(250, 250, 250);
  const darkInk: RgbColor = new RgbColor(11, 11, 13);
  if (candidate !== null && contrastRatio(candidate, bg) >= minRatio) {
    return candidate;
  }
  const lightRatio: number = contrastRatio(lightInk, bg);
  const darkRatio: number = contrastRatio(darkInk, bg);
  const best: RgbColor = lightRatio >= darkRatio ? lightInk : darkInk;
  if (candidate !== null) {
    repairs.push(`${tag}_auto`);
  }
  return best;
}

export function stripJsonCommentsAndTrailingCommas(raw: string): string {
  let noComments: string = '';
  let inStr: boolean = false;
  let escape: boolean = false;
  let i: number = 0;
  while (i < raw.length) {
    const ch: string = raw[i];
    if (inStr) {
      noComments += ch;
      if (escape) {
        escape = false;
      } else if (ch === '\\') {
        escape = true;
      } else if (ch === '"') {
        inStr = false;
      }
      i++;
      continue;
    }
    if (ch === '"') {
      inStr = true;
      noComments += ch;
      i++;
      continue;
    }
    if (ch === '/' && i + 1 < raw.length && raw[i + 1] === '/') {
      i += 2;
      while (i < raw.length && raw[i] !== '\n') { i++; }
      continue;
    }
    if (ch === '/' && i + 1 < raw.length && raw[i + 1] === '*') {
      i += 2;
      while (i + 1 < raw.length && !(raw[i] === '*' && raw[i + 1] === '/')) { i++; }
      i += 2;
      continue;
    }
    noComments += ch;
    i++;
  }

  let out: string = '';
  inStr = false;
  escape = false;
  i = 0;
  while (i < noComments.length) {
    const ch: string = noComments[i];
    if (inStr) {
      out += ch;
      if (escape) {
        escape = false;
      } else if (ch === '\\') {
        escape = true;
      } else if (ch === '"') {
        inStr = false;
      }
      i++;
      continue;
    }
    if (ch === '"') {
      inStr = true;
      out += ch;
      i++;
      continue;
    }
    if (ch === ',') {
      let j: number = i + 1;
      while (j < noComments.length && (noComments[j] === ' ' || noComments[j] === '\t' || noComments[j] === '\r' || noComments[j] === '\n')) {
        j++;
      }
      if (j < noComments.length && (noComments[j] === '}' || noComments[j] === ']')) {
        i++;
        continue;
      }
    }
    out += ch;
    i++;
  }
  return out;
}

export function normalizeThemeSlug(raw: string): string {
  const lowered: string = raw.trim().toLowerCase();
  let slug: string = '';
  let lastDash: boolean = false;
  for (let i: number = 0; i < lowered.length; i++) {
    const ch: string = lowered[i];
    const isAlnum: boolean = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9');
    if (isAlnum || ch === '_') {
      slug += ch;
      lastDash = false;
    } else if (ch === '-' || ch === ' ' || ch === '.' || ch === '/') {
      if (!lastDash && slug.length > 0) {
        slug += '-';
        lastDash = true;
      }
    }
  }
  while (slug.length > 0 && (slug[slug.length - 1] === '-' || slug[slug.length - 1] === '_')) {
    slug = slug.substring(0, slug.length - 1);
  }
  if (slug.length > MAX_THEME_ID_LEN) {
    slug = slug.substring(0, MAX_THEME_ID_LEN);
    while (slug.length > 0 && (slug[slug.length - 1] === '-' || slug[slug.length - 1] === '_')) {
      slug = slug.substring(0, slug.length - 1);
    }
  }
  return SLUG_RE.test(slug) ? slug : '';
}

export function isReservedThemeLabel(label: string): boolean {
  const norm: string = label.trim().toLowerCase();
  for (let i: number = 0; i < RESERVED_THEME_LABELS.length; i++) {
    if (RESERVED_THEME_LABELS[i] === norm) {
      return true;
    }
  }
  return false;
}

function getStr(obj: Record<string, Object>, key: string): string {
  const v: Object | undefined = obj[key];
  return typeof v === 'string' ? (v as string).trim() : '';
}

function getFirstStr(obj: Record<string, Object>, keys: string[]): string {
  for (let i: number = 0; i < keys.length; i++) {
    const s: string = getStr(obj, keys[i]);
    if (s !== '') { return s; }
  }
  return '';
}

function getObj(obj: Record<string, Object>, key: string): Record<string, Object> | null {
  const v: Object | undefined = obj[key];
  if (v !== undefined && v !== null && typeof v === 'object' && !Array.isArray(v)) {
    return v as Record<string, Object>;
  }
  return null;
}

function clampBgOpacity(kind: string, raw: number): number {
  if (!Number.isFinite(raw) || raw < 0) { return 0; }
  if (kind === BG_LAYER_AMBIENT_GLOW) {
    return Math.min(0.22, raw);
  }
  if (kind === BG_LAYER_SUBTLE_GRADIENT) {
    return Math.min(0.35, raw);
  }
  return 0;
}

export function parseThemeSpec(rawJsonc: string): ThemeParseResult {
  const res: ThemeParseResult = new ThemeParseResult();
  let parsed: Object;
  try {
    const cleaned: string = stripJsonCommentsAndTrailingCommas(rawJsonc);
    parsed = JSON.parse(cleaned) as Object;
  } catch (e) {
    res.error = `主题 JSON 解析失败: ${(e as Error).message}`;
    return res;
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    res.error = '主题定义必须是 JSON 对象';
    return res;
  }
  const obj: Record<string, Object> = parsed as Record<string, Object>;
  const rawId: string = getFirstStr(obj, ['id', 'slug', 'themeId']);
  const rawLabel: string = getFirstStr(obj, ['label', 'name', 'title']);
  const id: string = normalizeThemeSlug(rawId !== '' ? rawId : rawLabel);
  if (id === '') {
    res.error = '主题 id 无效，需满足 ^[a-z0-9][a-z0-9_-]{0,47}$';
    return res;
  }
  if (id === RESERVED_THEME_ID) {
    res.error = '主题 id 不能使用保留名 default';
    return res;
  }
  const label: string = rawLabel !== '' ? rawLabel : id;
  if (isReservedThemeLabel(label)) {
    res.error = `主题名称「${label}」为系统保留名，请更换其他名称`;
    return res;
  }

  const spec: ThemeSpec = new ThemeSpec();
  spec.id = id;
  spec.label = label;
  const rawMode: string = getStr(obj, 'mode').toLowerCase();
  spec.mode = (rawMode === 'light' || rawMode === 'dark') ? rawMode : 'both';
  spec.description = getStr(obj, 'description');

  const seedsObj: Record<string, Object> | null = getObj(obj, 'seeds');
  if (seedsObj !== null) {
    spec.seeds.background = getFirstStr(seedsObj, ['background', 'bg', 'paperBase']);
    spec.seeds.surface = getFirstStr(seedsObj, ['surface', 'card', 'glassBg']);
    spec.seeds.primary = getFirstStr(seedsObj, ['primary', 'accent']);
    spec.seeds.secondary = getFirstStr(seedsObj, ['secondary', 'accentSecondary']);
    spec.seeds.text = getFirstStr(seedsObj, ['text', 'textHi', 'foreground']);
    spec.seeds.mutedText = getFirstStr(seedsObj, ['mutedText', 'textMid']);
    spec.seeds.border = getFirstStr(seedsObj, ['border', 'glassBorder']);
    spec.seeds.ok = getFirstStr(seedsObj, ['ok', 'okAccent', 'success']);
    spec.seeds.warn = getFirstStr(seedsObj, ['warn', 'warnAccent', 'warning']);
    spec.seeds.error = getFirstStr(seedsObj, ['error', 'errorAccent', 'danger']);
    spec.seeds.codeBg = getFirstStr(seedsObj, ['codeBg', 'codeBackground']);
    spec.seeds.codeText = getFirstStr(seedsObj, ['codeText', 'codeForeground']);
    spec.seeds.inlineCodeText = getFirstStr(seedsObj, ['inlineCodeText', 'inlineCode']);
  }

  const ovObj: Record<string, Object> | null = getObj(obj, 'overrides');
  if (ovObj !== null) {
    spec.overrides.paperBase = getFirstStr(ovObj, ['paperBase', 'background', 'bg']);
    spec.overrides.glassBg = getFirstStr(ovObj, ['glassBg', 'card', 'surface']);
    spec.overrides.glassBgStrong = getFirstStr(ovObj, ['glassBgStrong', 'cardStrong', 'surfaceStrong']);
    spec.overrides.glassRail = getFirstStr(ovObj, ['glassRail', 'sidebar', 'rail']);
    spec.overrides.glassBorder = getFirstStr(ovObj, ['glassBorder', 'border']);
    spec.overrides.glassBorderTop = getFirstStr(ovObj, ['glassBorderTop', 'borderTop']);
    spec.overrides.glassBorderSubtle = getFirstStr(ovObj, ['glassBorderSubtle', 'borderSubtle']);
    spec.overrides.textHi = getFirstStr(ovObj, ['textHi', 'text', 'foreground']);
    spec.overrides.textMid = getFirstStr(ovObj, ['textMid', 'mutedText']);
    spec.overrides.textLow = getFirstStr(ovObj, ['textLow', 'subtleText']);
    spec.overrides.accent = getFirstStr(ovObj, ['accent', 'primary']);
    spec.overrides.onAccent = getFirstStr(ovObj, ['onAccent', 'onPrimary']);
    spec.overrides.accentSoft = getFirstStr(ovObj, ['accentSoft', 'primarySoft']);
    spec.overrides.bubbleUser = getFirstStr(ovObj, ['bubbleUser', 'userBubble']);
    spec.overrides.bubbleUserTop = getFirstStr(ovObj, ['bubbleUserTop', 'userBubbleTop']);
    spec.overrides.onBubbleUser = getFirstStr(ovObj, ['onBubbleUser', 'onUserBubble']);
    spec.overrides.codeBg = getFirstStr(ovObj, ['codeBg', 'codeBackground']);
    spec.overrides.codeText = getFirstStr(ovObj, ['codeText', 'codeForeground']);
    spec.overrides.inlineCodeText = getFirstStr(ovObj, ['inlineCodeText', 'inlineCode']);
    spec.overrides.okAccent = getFirstStr(ovObj, ['okAccent', 'ok', 'success']);
    spec.overrides.warnAccent = getFirstStr(ovObj, ['warnAccent', 'warn', 'warning']);
    spec.overrides.errorAccent = getFirstStr(ovObj, ['errorAccent', 'error', 'danger']);
  }

  // Allow flat top-level seed keys for concise tool calls
  if (spec.seeds.primary === '') {
    spec.seeds.primary = getFirstStr(obj, ['primary', 'accent']);
  }
  if (spec.seeds.background === '') {
    spec.seeds.background = getFirstStr(obj, ['background', 'paperBase']);
  }
  if (spec.seeds.surface === '') {
    spec.seeds.surface = getFirstStr(obj, ['surface', 'card', 'glassBg']);
  }
  if (spec.seeds.text === '') {
    spec.seeds.text = getFirstStr(obj, ['text', 'textHi', 'foreground']);
  }
  if (spec.seeds.ok === '') {
    spec.seeds.ok = getFirstStr(obj, ['ok', 'okAccent', 'success']);
  }
  if (spec.seeds.warn === '') {
    spec.seeds.warn = getFirstStr(obj, ['warn', 'warnAccent', 'warning']);
  }
  if (spec.seeds.error === '') {
    spec.seeds.error = getFirstStr(obj, ['error', 'errorAccent', 'danger']);
  }
  if (spec.seeds.mutedText === '') {
    spec.seeds.mutedText = getFirstStr(obj, ['mutedText', 'textMid']);
  }
  if (spec.seeds.border === '') {
    spec.seeds.border = getFirstStr(obj, ['border', 'glassBorder']);
  }
  if (spec.seeds.codeBg === '') {
    spec.seeds.codeBg = getFirstStr(obj, ['codeBg', 'codeBackground']);
  }
  if (spec.seeds.codeText === '') {
    spec.seeds.codeText = getFirstStr(obj, ['codeText', 'codeForeground']);
  }
  if (spec.seeds.inlineCodeText === '') {
    spec.seeds.inlineCodeText = getFirstStr(obj, ['inlineCodeText', 'inlineCode']);
  }

  const bgObj: Record<string, Object> | null = getObj(obj, 'backgroundLayer');
  if (bgObj !== null) {
    const rawKind: string = getStr(bgObj, 'kind').toLowerCase();
    const kind: string = (rawKind === BG_LAYER_SUBTLE_GRADIENT || rawKind === BG_LAYER_AMBIENT_GLOW)
      ? rawKind : BG_LAYER_NONE;
    spec.backgroundLayer.kind = kind;
    spec.backgroundLayer.colorA = getFirstStr(bgObj, ['colorA', 'from', 'color']);
    spec.backgroundLayer.colorB = getFirstStr(bgObj, ['colorB', 'to']);
    const rawOp: Object | undefined = bgObj['opacity'];
    const numOp: number = typeof rawOp === 'number' ? rawOp as number : (kind === BG_LAYER_AMBIENT_GLOW ? 0.14 : (kind === BG_LAYER_SUBTLE_GRADIENT ? 0.22 : 0));
    spec.backgroundLayer.opacity = clampBgOpacity(kind, numOp);
  }

  res.ok = true;
  res.spec = spec;
  return res;
}

function firstValidRgb(candidates: string[], fallback: RgbColor): RgbColor {
  for (let i: number = 0; i < candidates.length; i++) {
    const parsed: RgbColor | null = parseHexColor(candidates[i]);
    if (parsed !== null) {
      return parsed;
    }
  }
  return fallback;
}

function firstValidRgbNullable(candidates: string[]): RgbColor | null {
  for (let i: number = 0; i < candidates.length; i++) {
    const parsed: RgbColor | null = parseHexColor(candidates[i]);
    if (parsed !== null) {
      return parsed;
    }
  }
  return null;
}

export function deriveSkinScheme(spec: ThemeSpec, isDark: boolean): DerivedThemeResult {
  const result: DerivedThemeResult = new DerivedThemeResult();
  const base: SkinScheme = schemeForBase(isDark);
  const repairs: string[] = [];

  const basePaper: RgbColor = firstValidRgb([base.paperBase], new RgbColor(isDark ? 11 : 250, isDark ? 11 : 250, isDark ? 13 : 250));
  const baseCard: RgbColor = firstValidRgb([base.glassBg], new RgbColor(isDark ? 21 : 255, isDark ? 21 : 255, isDark ? 24 : 255));
  const baseTextHi: RgbColor = firstValidRgb([base.textHi], new RgbColor(isDark ? 250 : 24, isDark ? 250 : 24, isDark ? 250 : 27));
  const baseTextMid: RgbColor = firstValidRgb([base.textMid], new RgbColor(isDark ? 161 : 82, isDark ? 161 : 82, isDark ? 170 : 91));
  const baseTextLow: RgbColor = firstValidRgb([base.textLow], new RgbColor(isDark ? 139 : 113, isDark ? 139 : 113, isDark ? 148 : 122));
  const baseAccent: RgbColor = firstValidRgb([base.accent], baseTextHi);
  const baseCodeBg: RgbColor = firstValidRgb([base.codeBg], new RgbColor(isDark ? 17 : 20, isDark ? 17 : 20, isDark ? 20 : 23));
  const baseCodeText: RgbColor = firstValidRgb([base.codeText], new RgbColor(244, 244, 246));
  const baseOk: RgbColor = firstValidRgb([base.okAccent], new RgbColor(isDark ? 52 : 21, isDark ? 211 : 128, isDark ? 153 : 61));
  const baseWarn: RgbColor = firstValidRgb([base.warnAccent], new RgbColor(isDark ? 251 : 180, isDark ? 191 : 83, isDark ? 36 : 9));
  const baseErr: RgbColor = firstValidRgb([base.errorAccent], new RgbColor(isDark ? 248 : 220, isDark ? 113 : 38, isDark ? 113 : 38));

  // Background polarity guardrail
  let bg: RgbColor = firstValidRgb([spec.overrides.paperBase, spec.seeds.background], basePaper);
  if (!isDark && relativeLuminance(bg) < 0.35) {
    bg = ensureMinLuminance(bg, 0.55, repairs, 'paperBase');
  } else if (isDark && relativeLuminance(bg) > 0.35) {
    bg = ensureMaxLuminance(bg, 0.16, repairs, 'paperBase');
  }

  // Matte card / strong card polarity clamp
  const derivedCard: RgbColor = isDark
    ? mixRgb(new RgbColor(255, 255, 255), bg, 0.05)
    : mixRgb(new RgbColor(255, 255, 255), bg, 0.65);
  let card: RgbColor = firstValidRgb([spec.overrides.glassBg, spec.seeds.surface], derivedCard);
  if (!isDark && relativeLuminance(card) < 0.45) {
    card = ensureMinLuminance(card, 0.68, repairs, 'glassBg');
  } else if (isDark && relativeLuminance(card) > 0.32) {
    card = ensureMaxLuminance(card, 0.18, repairs, 'glassBg');
  }

  const derivedCardStrong: RgbColor = isDark
    ? mixRgb(new RgbColor(255, 255, 255), card, 0.06)
    : mixRgb(new RgbColor(255, 255, 255), card, 0.45);
  const cardStrong: RgbColor = firstValidRgb([spec.overrides.glassBgStrong], derivedCardStrong);

  // Primary / accent >= 3.05 vs bg & card
  const rawPrimary: RgbColor = firstValidRgb([spec.overrides.accent, spec.seeds.primary], baseAccent);
  const accent: RgbColor = ensureContrastAgainst(rawPrimary, bg, card, 3.05, isDark, repairs, 'accent');
  const onAccentRaw: RgbColor | null = firstValidRgbNullable([spec.overrides.onAccent]);
  const onAccent: RgbColor = pickBestOnColor(accent, onAccentRaw, 4.55, repairs, 'onAccent');

  // Text tiers
  const rawTextHi: RgbColor = firstValidRgb([spec.overrides.textHi, spec.seeds.text], baseTextHi);
  const textHi: RgbColor = ensureContrastAgainst(rawTextHi, bg, card, 4.55, isDark, repairs, 'textHi');

  const rawTextMid: RgbColor = firstValidRgb([spec.overrides.textMid, spec.seeds.mutedText], mixRgb(textHi, card, 0.66));
  const textMid: RgbColor = ensureContrastAgainst(rawTextMid, card, card, 4.55, isDark, repairs, 'textMid');

  const rawTextLow: RgbColor = firstValidRgb([spec.overrides.textLow], mixRgb(textHi, card, 0.48));
  const textLow: RgbColor = ensureContrastAgainst(rawTextLow, card, card, 3.5, isDark, repairs, 'textLow');

  // Code surfaces
  const codeBg: RgbColor = firstValidRgb([spec.overrides.codeBg, spec.seeds.codeBg], baseCodeBg);
  const rawCodeText: RgbColor = firstValidRgb([spec.overrides.codeText, spec.seeds.codeText], baseCodeText);
  const codeText: RgbColor = ensureContrastAgainst(rawCodeText, codeBg, codeBg, 4.55, true, repairs, 'codeText');
  const rawInlineCode: RgbColor = firstValidRgb([spec.overrides.inlineCodeText, spec.seeds.inlineCodeText], accent);
  const inlineCodeText: RgbColor = ensureContrastAgainst(rawInlineCode, card, card, 4.55, isDark, repairs, 'inlineCodeText');

  // Status accents >= 3.05 vs card
  const okAccent: RgbColor = ensureContrastAgainst(
    firstValidRgb([spec.overrides.okAccent, spec.seeds.ok], baseOk),
    card, card, 3.05, isDark, repairs, 'okAccent'
  );
  const warnAccent: RgbColor = ensureContrastAgainst(
    firstValidRgb([spec.overrides.warnAccent, spec.seeds.warn], baseWarn),
    card, card, 3.05, isDark, repairs, 'warnAccent'
  );
  const errorAccent: RgbColor = ensureContrastAgainst(
    firstValidRgb([spec.overrides.errorAccent, spec.seeds.error], baseErr),
    card, card, 3.05, isDark, repairs, 'errorAccent'
  );

  // User bubble derivation
  const bubbleUser: RgbColor = firstValidRgb([spec.overrides.bubbleUser], mixRgb(accent, card, 0.14));
  const bubbleUserTop: RgbColor = firstValidRgb([spec.overrides.bubbleUserTop], mixRgb(accent, card, 0.18));
  const rawOnBubble: RgbColor | null = firstValidRgbNullable([spec.overrides.onBubbleUser]);
  const onBubbleUser: RgbColor = pickBestOnColor(bubbleUser, rawOnBubble, 4.55, repairs, 'onBubbleUser');

  // Borders & rail
  const inkForBorder: RgbColor = isDark ? new RgbColor(250, 250, 250) : new RgbColor(24, 24, 27);
  const borderSeed: RgbColor | null = firstValidRgbNullable([spec.overrides.glassBorder, spec.seeds.border]);
  const borderBase: RgbColor = borderSeed !== null ? borderSeed : inkForBorder;

  const s: SkinScheme = new SkinScheme();
  s.themeId = spec.id;
  s.themeLabel = spec.label;
  s.isDark = isDark;
  s.paperBase = rgbToHex(bg);
  s.glassBg = rgbToHex(card);
  s.glassBgStrong = isDark ? rgbToHex(cardStrong) : rgbToArgbHex(cardStrong, 0xF7);
  s.glassRail = spec.overrides.glassRail !== '' ? spec.overrides.glassRail : rgbToArgbHex(inkForBorder, isDark ? 0x1F : 0x17);
  s.glassBorder = borderSeed !== null ? rgbToArgbHex(borderBase, isDark ? 0x26 : 0x22) : rgbToArgbHex(inkForBorder, isDark ? 0x1A : 0x17);
  s.glassBorderTop = spec.overrides.glassBorderTop !== '' ? spec.overrides.glassBorderTop : rgbToArgbHex(borderBase, isDark ? 0x29 : 0x24);
  s.glassBorderSubtle = spec.overrides.glassBorderSubtle !== '' ? spec.overrides.glassBorderSubtle : rgbToArgbHex(inkForBorder, isDark ? 0x12 : 0x0F);
  s.textHi = rgbToHex(textHi);
  s.textMid = rgbToHex(textMid);
  s.textLow = rgbToHex(textLow);
  s.accent = rgbToHex(accent);
  s.onAccent = rgbToHex(onAccent);
  s.accentSoft = spec.overrides.accentSoft !== '' ? spec.overrides.accentSoft : rgbToArgbHex(accent, isDark ? 0x24 : 0x1A);
  s.bubbleUser = rgbToHex(bubbleUser);
  s.bubbleUserTop = rgbToHex(bubbleUserTop);
  s.onBubbleUser = rgbToHex(onBubbleUser);
  s.codeBg = rgbToHex(codeBg);
  s.codeText = rgbToHex(codeText);
  s.inlineCodeText = rgbToHex(inlineCodeText);
  s.okAccent = rgbToHex(okAccent);
  s.warnAccent = rgbToHex(warnAccent);
  s.errorAccent = rgbToHex(errorAccent);

  // Optional background layer clamped to strict safety caps
  const kind: string = spec.backgroundLayer.kind;
  if (kind === BG_LAYER_SUBTLE_GRADIENT || kind === BG_LAYER_AMBIENT_GLOW) {
    const colA: RgbColor = firstValidRgb([spec.backgroundLayer.colorA], accent);
    const colB: RgbColor = firstValidRgb([spec.backgroundLayer.colorB], bg);
    s.bgLayerKind = kind;
    s.bgLayerColorA = rgbToHex(colA);
    s.bgLayerColorB = rgbToHex(colB);
    s.bgLayerOpacity = clampBgOpacity(kind, spec.backgroundLayer.opacity);
  } else {
    s.bgLayerKind = '';
    s.bgLayerColorA = '#00000000';
    s.bgLayerColorB = '#00000000';
    s.bgLayerOpacity = 0;
  }

  result.ok = true;
  result.scheme = s;
  result.repairs = repairs;
  return result;
}

export function parseCustomThemesList(json: string): ThemeSpec[] {
  const out: ThemeSpec[] = [];
  if (json.trim() === '') { return out; }
  try {
    const raw: Object = JSON.parse(json) as Object;
    if (!Array.isArray(raw)) { return out; }
    const arr: Object[] = raw as Object[];
    for (let i: number = 0; i < arr.length && out.length < MAX_CUSTOM_THEMES; i++) {
      const parsed: ThemeParseResult = parseThemeSpec(JSON.stringify(arr[i]));
      if (parsed.ok && parsed.spec !== null) {
        out.push(parsed.spec);
      }
    }
  } catch (_e) {
    return out;
  }
  return out;
}

export function findCustomTheme(list: ThemeSpec[], themeId: string): ThemeSpec | null {
  if (themeId === '' || themeId === THEME_ID_DEFAULT) { return null; }
  for (let i: number = 0; i < list.length; i++) {
    if (list[i].id === themeId) {
      return list[i];
    }
  }
  return null;
}

export function upsertCustomTheme(list: ThemeSpec[], spec: ThemeSpec): ThemeSpec[] {
  const out: ThemeSpec[] = [];
  let replaced: boolean = false;
  for (let i: number = 0; i < list.length; i++) {
    if (list[i].id === spec.id) {
      out.push(spec);
      replaced = true;
    } else {
      out.push(list[i]);
    }
  }
  if (!replaced) {
    out.push(spec);
  }
  if (out.length > MAX_CUSTOM_THEMES) {
    return out.slice(out.length - MAX_CUSTOM_THEMES);
  }
  return out;
}

export function removeCustomTheme(list: ThemeSpec[], themeId: string): ThemeSpec[] {
  const out: ThemeSpec[] = [];
  for (let i: number = 0; i < list.length; i++) {
    if (list[i].id !== themeId) {
      out.push(list[i]);
    }
  }
  return out;
}
