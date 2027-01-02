export const MAX_GRADIENT_OPACITY: number = 0.35;
export const MAX_GLOW_OPACITY: number = 0.22;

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

export function clampBgOpacity(kind: string, raw: number): number {
  if (!Number.isFinite(raw) || raw < 0) { return 0; }
  if (kind === 'ambient_glow') {
    return Math.min(MAX_GLOW_OPACITY, raw);
  }
  if (kind === 'subtle_gradient') {
    return Math.min(MAX_GRADIENT_OPACITY, raw);
  }
  return 0;
}

// Flatten translucent #AARRGGBB over an opaque backdrop before WCAG luminance/contrast math.
export function flattenOver(fg: RgbColor, backdrop: RgbColor): RgbColor {
  if (fg.a >= 255) {
    return new RgbColor(fg.r, fg.g, fg.b, 255);
  }
  const alpha: number = Math.max(0, Math.min(1, fg.a / 255));
  return new RgbColor(
    fg.r * alpha + backdrop.r * (1 - alpha),
    fg.g * alpha + backdrop.g * (1 - alpha),
    fg.b * alpha + backdrop.b * (1 - alpha),
    255
  );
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

export function ensureMinLuminance(color: RgbColor, minL: number, repairs: string[], tag: string): RgbColor {
  if (relativeLuminance(color) >= minL) { return color; }
  const white: RgbColor = new RgbColor(255, 255, 255);
  for (let i: number = 1; i <= 40; i++) {
    const cur: RgbColor = mixRgb(white, color, i / 40);
    if (relativeLuminance(cur) >= minL) {
      repairs.push(`${tag}_lifted`);
      return cur;
    }
  }
  repairs.push(`${tag}_lifted`);
  return new RgbColor(250, 250, 250);
}

export function ensureMaxLuminance(color: RgbColor, maxL: number, repairs: string[], tag: string): RgbColor {
  if (relativeLuminance(color) <= maxL) { return color; }
  const black: RgbColor = new RgbColor(11, 11, 13);
  for (let i: number = 1; i <= 40; i++) {
    const cur: RgbColor = mixRgb(black, color, i / 40);
    if (relativeLuminance(cur) <= maxL) {
      repairs.push(`${tag}_darkened`);
      return cur;
    }
  }
  repairs.push(`${tag}_darkened`);
  return black;
}

export function ensureContrastAgainst(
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
    const cand: RgbColor = mixRgb(primaryTarget, fg, i / 40);
    if (contrastRatio(cand, bgA) >= minRatio && contrastRatio(cand, bgB) >= minRatio) {
      repairs.push(`${tag}_contrast`);
      return cand;
    }
  }
  for (let i: number = 1; i <= 40; i++) {
    const cand: RgbColor = mixRgb(altTarget, fg, i / 40);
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

export function pickBestOnColor(
  bg: RgbColor,
  candidate: RgbColor | null,
  minRatio: number,
  repairs: string[],
  tag: string
): RgbColor {
  const lightInk: RgbColor = new RgbColor(250, 250, 250);
  const darkInk: RgbColor = new RgbColor(11, 11, 13);
  if (candidate !== null && contrastRatio(candidate, bg) >= minRatio) {
    return candidate;
  }
  const best: RgbColor = contrastRatio(lightInk, bg) >= contrastRatio(darkInk, bg) ? lightInk : darkInk;
  if (candidate !== null) {
    repairs.push(`${tag}_auto`);
  }
  return best;
}

export function clampOverlayHex(raw: string, fallback: string, maxAlpha: number): string {
  const parsed: RgbColor | null = parseHexColor(raw);
  if (parsed === null) { return fallback; }
  const maxByte: number = Math.round(Math.max(0, Math.min(1, maxAlpha)) * 255);
  return rgbToArgbHex(parsed, Math.min(parsed.a, maxByte));
}
