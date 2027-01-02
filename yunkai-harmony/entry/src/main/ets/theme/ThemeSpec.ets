import { SkinScheme, THEME_ID_DEFAULT, schemeForBase } from './Schemes';
import {
  MAX_GLOW_OPACITY,
  MAX_GRADIENT_OPACITY,
  RgbColor,
  clampBgOpacity,
  clampOverlayHex,
  contrastRatio,
  contrastRatioHex,
  ensureContrastAgainst,
  ensureMaxLuminance,
  ensureMinLuminance,
  flattenOver,
  mixRgb,
  parseHexColor,
  pickBestOnColor,
  relativeLuminance,
  rgbToArgbHex,
  rgbToHex
} from './ThemeColorMath';

export { MAX_GLOW_OPACITY, MAX_GRADIENT_OPACITY, clampBgOpacity, contrastRatioHex, parseHexColor };

export const MAX_CUSTOM_THEMES: number = 32;
export const MAX_THEME_ID_LEN: number = 48;
export const MAX_THEME_LABEL_LEN: number = 40;
export const MAX_THEME_JSON_BYTES: number = 65536;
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

export class ThemeUpsertResult {
  public ok: boolean = false;
  public error: string = '';
  public list: ThemeSpec[] = [];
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

function getFirstStr(obj: Record<string, Object> | null, keys: string[]): string {
  if (obj === null) { return ''; }
  for (let i: number = 0; i < keys.length; i++) {
    const s: string = getStr(obj, keys[i]);
    if (s !== '') { return s; }
  }
  return '';
}

function getSeedStr(seedsObj: Record<string, Object> | null, rootObj: Record<string, Object>, keys: string[]): string {
  const fromSeeds: string = getFirstStr(seedsObj, keys);
  if (fromSeeds !== '') { return fromSeeds; }
  return getFirstStr(rootObj, keys);
}

function getObj(obj: Record<string, Object>, key: string): Record<string, Object> | null {
  const v: Object | undefined = obj[key];
  if (v !== undefined && v !== null && typeof v === 'object' && !Array.isArray(v)) {
    return v as Record<string, Object>;
  }
  return null;
}

export function parseThemeSpec(rawJsonc: string): ThemeParseResult {
  const res: ThemeParseResult = new ThemeParseResult();
  if (rawJsonc.length > MAX_THEME_JSON_BYTES) {
    res.error = `主题定义过大，超过 ${MAX_THEME_JSON_BYTES} 字节上限`;
    return res;
  }
  let parsed: Object;
  try {
    parsed = JSON.parse(stripJsonCommentsAndTrailingCommas(rawJsonc)) as Object;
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
  if (id === THEME_ID_DEFAULT) {
    res.error = '主题 id 不能使用保留名 default';
    return res;
  }
  const label: string = (rawLabel !== '' ? rawLabel : id).substring(0, MAX_THEME_LABEL_LEN).trim();
  if (label === '' || isReservedThemeLabel(label)) {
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
  spec.seeds.background = getSeedStr(seedsObj, obj, ['background', 'bg', 'paperBase']);
  spec.seeds.surface = getSeedStr(seedsObj, obj, ['surface', 'card', 'glassBg']);
  spec.seeds.primary = getSeedStr(seedsObj, obj, ['primary', 'accent']);
  spec.seeds.secondary = getSeedStr(seedsObj, obj, ['secondary', 'accentSecondary']);
  spec.seeds.text = getSeedStr(seedsObj, obj, ['text', 'textHi', 'foreground']);
  spec.seeds.mutedText = getSeedStr(seedsObj, obj, ['mutedText', 'textMid']);
  spec.seeds.border = getSeedStr(seedsObj, obj, ['border', 'glassBorder']);
  spec.seeds.ok = getSeedStr(seedsObj, obj, ['ok', 'okAccent', 'success']);
  spec.seeds.warn = getSeedStr(seedsObj, obj, ['warn', 'warnAccent', 'warning']);
  spec.seeds.error = getSeedStr(seedsObj, obj, ['error', 'errorAccent', 'danger']);
  spec.seeds.codeBg = getSeedStr(seedsObj, obj, ['codeBg', 'codeBackground']);
  spec.seeds.codeText = getSeedStr(seedsObj, obj, ['codeText', 'codeForeground']);
  spec.seeds.inlineCodeText = getSeedStr(seedsObj, obj, ['inlineCodeText', 'inlineCode']);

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

  const bgObj: Record<string, Object> | null = getObj(obj, 'backgroundLayer');
  if (bgObj !== null) {
    const rawKind: string = getStr(bgObj, 'kind').toLowerCase();
    const kind: string = (rawKind === BG_LAYER_SUBTLE_GRADIENT || rawKind === BG_LAYER_AMBIENT_GLOW)
      ? rawKind : BG_LAYER_NONE;
    spec.backgroundLayer.kind = kind;
    spec.backgroundLayer.colorA = getFirstStr(bgObj, ['colorA', 'from', 'color']);
    spec.backgroundLayer.colorB = getFirstStr(bgObj, ['colorB', 'to']);
    const rawOp: Object | undefined = bgObj['opacity'];
    const numOp: number = typeof rawOp === 'number'
      ? rawOp as number
      : (kind === BG_LAYER_AMBIENT_GLOW ? 0.14 : (kind === BG_LAYER_SUBTLE_GRADIENT ? 0.22 : 0));
    spec.backgroundLayer.opacity = clampBgOpacity(kind, numOp);
  }

  res.ok = true;
  res.spec = spec;
  return res;
}

function firstValidFlatRgb(candidates: string[], backdrop: RgbColor, fallback: RgbColor): RgbColor {
  for (let i: number = 0; i < candidates.length; i++) {
    const parsed: RgbColor | null = parseHexColor(candidates[i]);
    if (parsed !== null) {
      return flattenOver(parsed, backdrop);
    }
  }
  return fallback;
}

function firstValidFlatRgbNullable(candidates: string[], backdrop: RgbColor): RgbColor | null {
  for (let i: number = 0; i < candidates.length; i++) {
    const parsed: RgbColor | null = parseHexColor(candidates[i]);
    if (parsed !== null) {
      return flattenOver(parsed, backdrop);
    }
  }
  return null;
}

export function deriveSkinScheme(spec: ThemeSpec, isDark: boolean): DerivedThemeResult {
  const result: DerivedThemeResult = new DerivedThemeResult();
  const base: SkinScheme = schemeForBase(isDark);
  const repairs: string[] = [];

  const basePaper: RgbColor = firstValidFlatRgb([base.paperBase], new RgbColor(isDark ? 11 : 250, isDark ? 11 : 250, isDark ? 13 : 250), new RgbColor(isDark ? 11 : 250, isDark ? 11 : 250, isDark ? 13 : 250));
  const baseTextHi: RgbColor = firstValidFlatRgb([base.textHi], basePaper, new RgbColor(isDark ? 250 : 24, isDark ? 250 : 24, isDark ? 250 : 27));
  const baseAccent: RgbColor = firstValidFlatRgb([base.accent], basePaper, baseTextHi);
  const baseCodeBg: RgbColor = firstValidFlatRgb([base.codeBg], basePaper, new RgbColor(isDark ? 17 : 20, isDark ? 17 : 20, isDark ? 20 : 23));
  const baseCodeText: RgbColor = firstValidFlatRgb([base.codeText], baseCodeBg, new RgbColor(244, 244, 246));
  const baseOk: RgbColor = firstValidFlatRgb([base.okAccent], basePaper, new RgbColor(isDark ? 52 : 21, isDark ? 211 : 128, isDark ? 153 : 61));
  const baseWarn: RgbColor = firstValidFlatRgb([base.warnAccent], basePaper, new RgbColor(isDark ? 251 : 180, isDark ? 191 : 83, isDark ? 36 : 9));
  const baseErr: RgbColor = firstValidFlatRgb([base.errorAccent], basePaper, new RgbColor(isDark ? 248 : 220, isDark ? 113 : 38, isDark ? 113 : 38));

  let bg: RgbColor = firstValidFlatRgb([spec.overrides.paperBase, spec.seeds.background], basePaper, basePaper);
  if (!isDark && relativeLuminance(bg) < 0.35) {
    bg = ensureMinLuminance(bg, 0.55, repairs, 'paperBase');
  } else if (isDark && relativeLuminance(bg) > 0.35) {
    bg = ensureMaxLuminance(bg, 0.16, repairs, 'paperBase');
  }

  const derivedCard: RgbColor = isDark
    ? mixRgb(new RgbColor(255, 255, 255), bg, 0.05)
    : mixRgb(new RgbColor(255, 255, 255), bg, 0.65);
  let card: RgbColor = firstValidFlatRgb([spec.overrides.glassBg, spec.seeds.surface], bg, derivedCard);
  if (!isDark && relativeLuminance(card) < 0.45) {
    card = ensureMinLuminance(card, 0.68, repairs, 'glassBg');
  } else if (isDark && relativeLuminance(card) > 0.32) {
    card = ensureMaxLuminance(card, 0.18, repairs, 'glassBg');
  }

  const derivedCardStrong: RgbColor = isDark
    ? mixRgb(new RgbColor(255, 255, 255), card, 0.06)
    : mixRgb(new RgbColor(255, 255, 255), card, 0.45);
  let cardStrong: RgbColor = firstValidFlatRgb([spec.overrides.glassBgStrong], card, derivedCardStrong);
  if (!isDark && relativeLuminance(cardStrong) < 0.45) {
    cardStrong = ensureMinLuminance(cardStrong, 0.72, repairs, 'glassBgStrong');
  } else if (isDark && relativeLuminance(cardStrong) > 0.32) {
    cardStrong = ensureMaxLuminance(cardStrong, 0.22, repairs, 'glassBgStrong');
  }

  const rawPrimary: RgbColor = firstValidFlatRgb([spec.overrides.accent, spec.seeds.primary], bg, baseAccent);
  const accent: RgbColor = ensureContrastAgainst(rawPrimary, bg, card, 3.05, isDark, repairs, 'accent');
  const onAccentRaw: RgbColor | null = firstValidFlatRgbNullable([spec.overrides.onAccent], accent);
  const onAccent: RgbColor = pickBestOnColor(accent, onAccentRaw, 4.55, repairs, 'onAccent');

  const rawTextHi: RgbColor = firstValidFlatRgb([spec.overrides.textHi, spec.seeds.text], card, baseTextHi);
  const textHi: RgbColor = ensureContrastAgainst(rawTextHi, bg, card, 4.55, isDark, repairs, 'textHi');

  const rawTextMid: RgbColor = firstValidFlatRgb([spec.overrides.textMid, spec.seeds.mutedText], card, mixRgb(textHi, card, 0.66));
  const textMid: RgbColor = ensureContrastAgainst(rawTextMid, card, card, 4.55, isDark, repairs, 'textMid');

  const rawTextLow: RgbColor = firstValidFlatRgb([spec.overrides.textLow], card, mixRgb(textHi, card, 0.48));
  const textLow: RgbColor = ensureContrastAgainst(rawTextLow, card, card, 3.5, isDark, repairs, 'textLow');

  const codeBg: RgbColor = firstValidFlatRgb([spec.overrides.codeBg, spec.seeds.codeBg], bg, baseCodeBg);
  const rawCodeText: RgbColor = firstValidFlatRgb([spec.overrides.codeText, spec.seeds.codeText], codeBg, baseCodeText);
  const codeText: RgbColor = ensureContrastAgainst(rawCodeText, codeBg, codeBg, 4.55, true, repairs, 'codeText');
  const rawInlineCode: RgbColor = firstValidFlatRgb([spec.overrides.inlineCodeText, spec.seeds.inlineCodeText], card, accent);
  const inlineCodeText: RgbColor = ensureContrastAgainst(rawInlineCode, card, card, 4.55, isDark, repairs, 'inlineCodeText');

  const okAccent: RgbColor = ensureContrastAgainst(
    firstValidFlatRgb([spec.overrides.okAccent, spec.seeds.ok], card, baseOk),
    card, card, 3.05, isDark, repairs, 'okAccent'
  );
  const warnAccent: RgbColor = ensureContrastAgainst(
    firstValidFlatRgb([spec.overrides.warnAccent, spec.seeds.warn], card, baseWarn),
    card, card, 3.05, isDark, repairs, 'warnAccent'
  );
  const errorAccent: RgbColor = ensureContrastAgainst(
    firstValidFlatRgb([spec.overrides.errorAccent, spec.seeds.error], card, baseErr),
    card, card, 3.05, isDark, repairs, 'errorAccent'
  );

  const bubbleUser: RgbColor = firstValidFlatRgb([spec.overrides.bubbleUser], bg, mixRgb(accent, card, 0.14));
  const bubbleUserTop: RgbColor = firstValidFlatRgb([spec.overrides.bubbleUserTop], bg, mixRgb(accent, card, 0.18));
  const rawOnBubble: RgbColor | null = firstValidFlatRgbNullable([spec.overrides.onBubbleUser], bubbleUser);
  const onBubbleUser: RgbColor = pickBestOnColor(bubbleUser, rawOnBubble, 4.55, repairs, 'onBubbleUser');

  const inkForBorder: RgbColor = isDark ? new RgbColor(250, 250, 250) : new RgbColor(24, 24, 27);
  const borderSeed: RgbColor | null = firstValidFlatRgbNullable([spec.overrides.glassBorder, spec.seeds.border], card);
  const borderBase: RgbColor = borderSeed !== null ? borderSeed : inkForBorder;

  const defaultRail: string = rgbToArgbHex(inkForBorder, isDark ? 0x1F : 0x17);
  const defaultBorderTop: string = rgbToArgbHex(borderBase, isDark ? 0x29 : 0x24);
  const defaultBorderSubtle: string = rgbToArgbHex(inkForBorder, isDark ? 0x12 : 0x0F);
  const defaultAccentSoft: string = rgbToArgbHex(accent, isDark ? 0x24 : 0x1A);

  const s: SkinScheme = new SkinScheme();
  s.themeId = spec.id;
  s.themeLabel = spec.label;
  s.isDark = isDark;
  s.paperBase = rgbToHex(bg);
  s.glassBg = rgbToHex(card);
  s.glassBgStrong = isDark ? rgbToHex(cardStrong) : rgbToArgbHex(cardStrong, 0xF7);
  s.glassRail = clampOverlayHex(spec.overrides.glassRail, defaultRail, MAX_GRADIENT_OPACITY);
  s.glassBorder = borderSeed !== null
    ? rgbToArgbHex(borderBase, isDark ? 0x26 : 0x22)
    : rgbToArgbHex(inkForBorder, isDark ? 0x1A : 0x17);
  s.glassBorderTop = clampOverlayHex(spec.overrides.glassBorderTop, defaultBorderTop, MAX_GRADIENT_OPACITY);
  s.glassBorderSubtle = clampOverlayHex(spec.overrides.glassBorderSubtle, defaultBorderSubtle, MAX_GLOW_OPACITY);
  s.textHi = rgbToHex(textHi);
  s.textMid = rgbToHex(textMid);
  s.textLow = rgbToHex(textLow);
  s.accent = rgbToHex(accent);
  s.onAccent = rgbToHex(onAccent);
  s.accentSoft = clampOverlayHex(spec.overrides.accentSoft, defaultAccentSoft, MAX_GLOW_OPACITY);
  s.bubbleUser = rgbToHex(bubbleUser);
  s.bubbleUserTop = rgbToHex(bubbleUserTop);
  s.onBubbleUser = rgbToHex(onBubbleUser);
  s.codeBg = rgbToHex(codeBg);
  s.codeText = rgbToHex(codeText);
  s.inlineCodeText = rgbToHex(inlineCodeText);
  s.okAccent = rgbToHex(okAccent);
  s.warnAccent = rgbToHex(warnAccent);
  s.errorAccent = rgbToHex(errorAccent);

  const kind: string = spec.backgroundLayer.kind;
  if (kind === BG_LAYER_SUBTLE_GRADIENT || kind === BG_LAYER_AMBIENT_GLOW) {
    const colA: RgbColor = firstValidFlatRgb([spec.backgroundLayer.colorA], bg, accent);
    const colB: RgbColor = firstValidFlatRgb([spec.backgroundLayer.colorB], bg, bg);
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
  if (json.trim() === '' || json.length > MAX_THEME_JSON_BYTES * 8) { return out; }
  try {
    const raw: Object = JSON.parse(json) as Object;
    if (!Array.isArray(raw)) { return out; }
    const arr: Object[] = raw as Object[];
    const limit: number = Math.min(arr.length, MAX_CUSTOM_THEMES);
    for (let i: number = 0; i < limit; i++) {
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

export function upsertCustomTheme(list: ThemeSpec[], spec: ThemeSpec): ThemeUpsertResult {
  const res: ThemeUpsertResult = new ThemeUpsertResult();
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
    if (out.length >= MAX_CUSTOM_THEMES) {
      res.error = `自定义主题数量已达上限（${MAX_CUSTOM_THEMES}），请先删除旧主题再保存`;
      res.list = list;
      return res;
    }
    out.push(spec);
  }
  res.ok = true;
  res.list = out;
  return res;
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
