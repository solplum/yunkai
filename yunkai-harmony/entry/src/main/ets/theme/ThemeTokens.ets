import { curves } from '@kit.ArkUI';

export class ThemeTokens {
  static readonly FONT_SORA: string = 'Sora, HarmonyOS Sans';
  static readonly BLUR_CARD: number = 26;
  static readonly BLUR_DOCK: number = 30;
  static readonly R_CARD: number = 20;
  static readonly R_BUBBLE: number = 20;
  static readonly R_DOCK: number = 999;
  static readonly R_TIGHT: number = 5;
  static readonly BORDER_W: number = 0.75;
  static readonly RISE_MS: number = 560;

  static readonly MS_PRESS: number = 55;
  static readonly MS_RETURN: number = 150;
  static readonly MS_SUBTLE: number = 140;
  static readonly MS_STD: number = 210;
  static readonly MS_EMPH: number = 260;
  static readonly MS_SPRING: number = 360;

  static readonly EASE: curves.ICurve = curves.cubicBezierCurve(0.16, 1, 0.3, 1);
  static readonly EASE_PRESS: curves.ICurve = curves.cubicBezierCurve(0.2, 0.8, 0.2, 1);
  static readonly EASE_SPRING: curves.ICurve = curves.cubicBezierCurve(0.3, 1.38, 0.5, 1);
  static readonly SPRING_CRISP: curves.ICurve = curves.springMotion(0.34, 0.82);
  static readonly SPRING_FLUID: curves.ICurve = curves.springMotion(0.38, 0.76);
}

export function rubberBand(value: number, min: number, max: number, limit: number = 28): number {
  if (value >= min && value <= max) {
    return value;
  }
  const edge: number = value < min ? min : max;
  const excess: number = (value - edge) * 0.35;
  return edge + excess / (1 + Math.abs(excess) / limit);
}
