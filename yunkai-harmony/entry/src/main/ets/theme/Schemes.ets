export const THEME_ID_DEFAULT: string = 'default';
export const THEME_LABEL_LIGHT: string = '高级白';
export const THEME_LABEL_DARK: string = '高级黑';
export const THEME_LABEL_BASE: string = '极简基座';

export class SkinScheme {
  public themeId: string = 'default';
  public themeLabel: string = '高级白';
  public isDark: boolean = false;
  // Architectural surfaces (ArkUI #RRGGBB / #AARRGGBB)
  public paperBase: string = '#FAFAFA';
  public glassBg: string = '#FFFFFF';
  public glassBgStrong: string = '#F7FFFFFF';
  public glassRail: string = '#1718181B';
  public glassBorder: string = '#1718181B';
  public glassBorderTop: string = '#2418181B';
  public glassBorderSubtle: string = '#0F18181B';
  // Typography hierarchy
  public textHi: string = '#18181B';
  public textMid: string = '#52525B';
  public textLow: string = '#71717A';
  // Accent & foreground on accent
  public accent: string = '#18181B';
  public onAccent: string = '#FAFAFA';
  public accentSoft: string = '#1218181B';
  // User bubble
  public bubbleUserTop: string = '#F1F1F4';
  public bubbleUser: string = '#F1F1F4';
  public onBubbleUser: string = '#18181B';
  // Code blocks & inline code
  public codeBg: string = '#141417';
  public codeText: string = '#F4F4F6';
  public inlineCodeText: string = '#18181B';
  // Status accents
  public okAccent: string = '#15803D';
  public warnAccent: string = '#B45309';
  public errorAccent: string = '#DC2626';
  // Optional declarative background layer
  public bgLayerKind: string = '';
  public bgLayerColorA: string = '#00000000';
  public bgLayerColorB: string = '#00000000';
  public bgLayerOpacity: number = 0;

  static architectural(isDark: boolean): SkinScheme {
    const s = new SkinScheme();
    s.themeId = THEME_ID_DEFAULT;
    s.isDark = isDark;
    if (isDark) {
      s.themeLabel = THEME_LABEL_DARK;
      s.paperBase = '#0B0B0D';
      s.glassBg = '#151518';
      s.glassBgStrong = '#1E1E22';
      s.glassRail = '#1FFAFAFA';
      s.glassBorder = '#1AFAFAFA';
      s.glassBorderTop = '#29FAFAFA';
      s.glassBorderSubtle = '#12FAFAFA';
      s.textHi = '#FAFAFA';
      s.textMid = '#A1A1AA';
      s.textLow = '#8B8B94';
      s.accent = '#FAFAFA';
      s.onAccent = '#0B0B0D';
      s.accentSoft = '#17FAFAFA';
      s.bubbleUserTop = '#1C1C21';
      s.bubbleUser = '#1C1C21';
      s.onBubbleUser = '#FAFAFA';
      s.codeBg = '#111114';
      s.codeText = '#F4F4F6';
      s.inlineCodeText = '#E4E4E7';
      s.okAccent = '#34D399';
      s.warnAccent = '#FBBF24';
      s.errorAccent = '#F87171';
    } else {
      s.themeLabel = THEME_LABEL_LIGHT;
      s.paperBase = '#FAFAFA';
      s.glassBg = '#FFFFFF';
      s.glassBgStrong = '#F7FFFFFF';
      s.glassRail = '#1718181B';
      s.glassBorder = '#1718181B';
      s.glassBorderTop = '#2418181B';
      s.glassBorderSubtle = '#0F18181B';
      s.textHi = '#18181B';
      s.textMid = '#52525B';
      s.textLow = '#71717A';
      s.accent = '#18181B';
      s.onAccent = '#FAFAFA';
      s.accentSoft = '#1218181B';
      s.bubbleUserTop = '#F1F1F4';
      s.bubbleUser = '#F1F1F4';
      s.onBubbleUser = '#18181B';
      s.codeBg = '#141417';
      s.codeText = '#F4F4F6';
      s.inlineCodeText = '#18181B';
      s.okAccent = '#15803D';
      s.warnAccent = '#B45309';
      s.errorAccent = '#DC2626';
    }
    return s;
  }
}

export const ARCHITECTURAL_LIGHT: SkinScheme = SkinScheme.architectural(false);
export const ARCHITECTURAL_DARK: SkinScheme = SkinScheme.architectural(true);

export function schemeForBase(isDark: boolean): SkinScheme {
  return isDark ? ARCHITECTURAL_DARK : ARCHITECTURAL_LIGHT;
}
