import { pasteboard } from '@kit.BasicServicesKit';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';

export function copyPlainText(text: string): boolean {
  try {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setDataSync(data);
    return true;
  } catch (_e) {
    return false;
  }
}

@Component
export struct VectorGearBtn {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onTap: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Shape() {
        Path()
          .commands('M9 1.6 L9 3.6 M9 14.4 L9 16.4 M1.6 9 L3.6 9 M14.4 9 L16.4 9 M3.8 3.8 L5.2 5.2 M12.8 12.8 L14.2 14.2 M14.2 3.8 L12.8 5.2 M5.2 12.8 L3.8 14.2')
          .fill(Color.Transparent)
          .stroke(this.scheme.textHi)
          .strokeWidth(1.5)
          .strokeLineCap(LineCapStyle.Round)
      }
      .width(18)
      .height(18)
      .viewPort({ x: 0, y: 0, width: 18, height: 18 })

      Circle()
        .width(6.5)
        .height(6.5)
        .fill(Color.Transparent)
        .stroke(this.scheme.textHi)
        .strokeWidth(1.5)

      // Automation marker: opacity(0.01) stays visible in uitest dumpLayout
      Text('⚙')
        .fontSize(1)
        .opacity(0.01)
        .hitTestBehavior(HitTestMode.None)
    }
    .width(34)
    .height(34)
    .borderRadius(17)
    .backgroundColor(this.scheme.glassBg)
    .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
    .onClick(() => { this.onTap(); })
  }
}

@Component
export struct VectorPlusBtn {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @Prop disabled: boolean = false;
  @Prop rotated: boolean = false;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  onTap: () => void = (): void => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Shape() {
        Path()
          .commands('M9 3.5 L9 14.5 M3.5 9 L14.5 9')
          .fill(Color.Transparent)
          .stroke(this.scheme.textHi)
          .strokeWidth(1.7)
          .strokeLineCap(LineCapStyle.Round)
      }
      .width(18)
      .height(18)
      .viewPort({ x: 0, y: 0, width: 18, height: 18 })
      .rotate({ angle: this.rotated ? 45 : 0 })
      .animation(this.reducedMotionActive ? { duration: 0 } : { duration: ThemeTokens.MS_STD, curve: ThemeTokens.SPRING_CRISP })

      Text('＋')
        .fontSize(1)
        .opacity(0.01)
        .hitTestBehavior(HitTestMode.None)
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor(this.scheme.glassBg)
    .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
    .opacity(this.disabled ? 0.45 : 1)
    .enabled(!this.disabled)
    .onClick(() => { this.onTap(); })
  }
}

@Component
export struct VectorExpandIcon {
  @Prop colorHex: string = '#18181B';
  @Prop iconSize: number = 14;

  build() {
    Shape() {
      Path()
        .commands('M10 3 L14 3 L14 7 M14 3 L9.5 7.5 M7 14 L3 14 L3 10 M3 14 L7.5 9.5')
        .fill(Color.Transparent)
        .stroke(this.colorHex)
        .strokeWidth(1.5)
        .strokeLineCap(LineCapStyle.Round)
        .strokeLineJoin(LineJoinStyle.Round)
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .viewPort({ x: 0, y: 0, width: 17, height: 17 })
  }
}

@Component
export struct PaperPlaneSendBtn {
  @Prop @Watch('redraw') hasText: boolean = false;
  @Prop @Watch('redraw') isLoading: boolean = false;
  @StorageProp('scheme') @Watch('redraw') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') @Watch('redraw') reducedMotionActive: boolean = false;
  onSend: () => void = (): void => {};
  onStop: () => void = (): void => {};

  @State private launchX: number = 0;
  @State private launchY: number = 0;
  @State private launchRot: number = 0;
  @State private launchScale: number = 1;
  @State private launchOpacity: number = 1;
  @State private ringScale: number = 0.86;
  @State private ringOpacity: number = 0;
  @State private pressScale: number = 1;
  private launching: boolean = false;
  private timerA: number = -1;
  private timerB: number = -1;
  private ringTimer: number = -1;
  private canvasReady: boolean = false;
  private planeCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private isStopMode(): boolean {
    return this.isLoading && !this.hasText;
  }

  private redraw(_name: string): void {
    if (!this.canvasReady) { return; }
    const filled: boolean = this.hasText;
    const stroke: string = filled ? this.scheme.onAccent : this.scheme.textMid;
    const ctx: CanvasRenderingContext2D = this.planeCtx;
    ctx.clearRect(0, 0, 20, 20);
    ctx.strokeStyle = stroke;
    ctx.fillStyle = stroke;
    ctx.lineWidth = 1.6;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(17.5, 2.5);
    ctx.lineTo(12.5, 17.5);
    ctx.lineTo(9, 11);
    ctx.lineTo(2.5, 7.5);
    ctx.closePath();
    if (filled) {
      ctx.globalAlpha = 0.18;
      ctx.fill();
      ctx.globalAlpha = 1;
    }
    ctx.stroke();
    ctx.beginPath();
    ctx.moveTo(17.5, 2.5);
    ctx.lineTo(9, 11);
    ctx.stroke();
  }

  private clearTimers(): void {
    if (this.timerA !== -1) { clearTimeout(this.timerA); this.timerA = -1; }
    if (this.timerB !== -1) { clearTimeout(this.timerB); this.timerB = -1; }
    if (this.ringTimer !== -1) { clearTimeout(this.ringTimer); this.ringTimer = -1; }
    this.launching = false;
  }

  aboutToDisappear(): void {
    this.clearTimers();
  }

  private triggerSend(): void {
    if (this.isStopMode()) {
      this.onStop();
      return;
    }
    if (!this.hasText || this.launching) { return; }
    // Immediate dispatch so send never lags behind animation frames.
    this.onSend();
    if (this.reducedMotionActive) { return; }
    this.clearTimers();
    this.launching = true;
    this.getUIContext().animateTo({ duration: 65, curve: ThemeTokens.EASE_PRESS }, () => {
      this.launchX = -2.5;
      this.launchY = 2;
      this.launchRot = 6;
      this.launchScale = 0.94;
    });
    this.timerA = setTimeout((): void => {
      this.timerA = -1;
      this.getUIContext().animateTo({ duration: 180, curve: ThemeTokens.EASE }, () => {
        this.launchX = 22;
        this.launchY = -18;
        this.launchRot = -12;
        this.launchScale = 0.5;
        this.launchOpacity = 0;
      });
      this.ringScale = 0.85;
      this.ringOpacity = 0.65;
      this.ringTimer = setTimeout((): void => {
        this.ringTimer = -1;
        this.getUIContext().animateTo({ duration: 300, curve: ThemeTokens.EASE }, () => {
          this.ringScale = 1.32;
          this.ringOpacity = 0;
        });
      }, 16);
      this.timerB = setTimeout((): void => {
        this.timerB = -1;
        this.launchX = 0;
        this.launchY = 0;
        this.launchRot = 0;
        this.launchScale = 1;
        this.launchOpacity = 1;
        this.launching = false;
      }, 200);
    }, 65);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Circle({ width: 40, height: 40 })
        .fill(Color.Transparent)
        .stroke(this.scheme.accent)
        .strokeWidth(1.0)
        .scale({ x: this.ringScale, y: this.ringScale })
        .opacity(this.ringOpacity)
        .hitTestBehavior(HitTestMode.None)

      Circle({ width: 40, height: 40 })
        .fill(this.isStopMode() || this.hasText ? this.scheme.accent : this.scheme.glassBg)
        .stroke(this.isStopMode() || this.hasText ? Color.Transparent : this.scheme.glassBorder)
        .strokeWidth(ThemeTokens.BORDER_W)
        .animation({ duration: this.reducedMotionActive ? 0 : ThemeTokens.MS_STD, curve: ThemeTokens.EASE })

      if (this.isStopMode()) {
        Row()
          .width(12)
          .height(12)
          .borderRadius(3)
          .backgroundColor(this.scheme.onAccent)
          .transition(this.reducedMotionActive ? TransitionEffect.IDENTITY : TransitionEffect.OPACITY)
      } else {
        Canvas(this.planeCtx)
          .width(20)
          .height(20)
          .onReady(() => {
            this.canvasReady = true;
            this.redraw('');
          })
          .translate({ x: this.launchX, y: this.launchY })
          .rotate({ angle: this.launchRot })
          .scale({ x: this.launchScale, y: this.launchScale })
          .opacity(this.launchOpacity)
      }

      if (this.isLoading && this.hasText) {
        Circle({ width: 7, height: 7 })
          .fill(this.scheme.warnAccent)
          .stroke(this.scheme.paperBase)
          .strokeWidth(1)
          .position({ x: 30, y: 3 })
          .hitTestBehavior(HitTestMode.None)
      }

      Text(this.isStopMode() ? '■' : '↑')
        .fontSize(1)
        .opacity(0.01)
        .hitTestBehavior(HitTestMode.None)
    }
    .width(40)
    .height(40)
    .scale({ x: this.pressScale, y: this.pressScale })
    .onTouch((ev: TouchEvent) => {
      if (this.reducedMotionActive) { return; }
      if (ev.type === TouchType.Down) {
        this.getUIContext().animateTo({ duration: ThemeTokens.MS_PRESS, curve: ThemeTokens.EASE_PRESS }, () => {
          this.pressScale = 0.92;
        });
      } else if (ev.type === TouchType.Up || ev.type === TouchType.Cancel) {
        this.getUIContext().animateTo({ duration: ThemeTokens.MS_RETURN, curve: ThemeTokens.SPRING_CRISP }, () => {
          this.pressScale = 1;
        });
      }
    })
    .onClick(() => { this.triggerSend(); })
  }
}

@Component
export struct BreathOrb {
  @Prop orbSize: number = 22;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') @Watch('onRmChange') reducedMotionActive: boolean = false;
  @State private p1: boolean = false;
  @State private p2: boolean = false;
  @State private p3: boolean = false;
  private timers: number[] = [];

  aboutToAppear(): void { this.startRings(); }
  aboutToDisappear(): void { this.stopTimers(); }
  onRmChange(_name: string): void { this.stopTimers(); this.startRings(); }

  private stopTimers(): void {
    for (let i: number = 0; i < this.timers.length; i++) {
      clearTimeout(this.timers[i]);
    }
    this.timers = [];
  }

  private startRings(): void {
    if (this.reducedMotionActive) {
      this.p1 = false;
      this.p2 = false;
      this.p3 = false;
      return;
    }
    this.timers.push(setTimeout((): void => { this.p1 = true; }, 40));
    this.timers.push(setTimeout((): void => { this.p2 = true; }, 260));
    this.timers.push(setTimeout((): void => { this.p3 = true; }, 480));
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Circle().width(this.orbSize).height(this.orbSize)
        .fill(this.scheme.accentSoft)
        .scale({ x: this.p3 && !this.reducedMotionActive ? 1.0 : 0.64, y: this.p3 && !this.reducedMotionActive ? 1.0 : 0.64 })
        .opacity(this.reducedMotionActive ? 0.45 : (this.p3 ? 0.28 : 0.7))
        .animation(this.reducedMotionActive ? { duration: 0 } : { duration: 1500, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })
      Circle().width(this.orbSize * 0.74).height(this.orbSize * 0.74)
        .fill(Color.Transparent)
        .stroke(this.scheme.accent)
        .strokeWidth(1.2)
        .scale({ x: this.p2 && !this.reducedMotionActive ? 1.0 : 0.64, y: this.p2 && !this.reducedMotionActive ? 1.0 : 0.64 })
        .opacity(this.reducedMotionActive ? 0.78 : (this.p2 ? 0.88 : 0.4))
        .animation(this.reducedMotionActive ? { duration: 0 } : { duration: 1500, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })
      Circle().width(this.orbSize * 0.38).height(this.orbSize * 0.38)
        .fill(this.scheme.accent)
        .scale({ x: this.p1 && !this.reducedMotionActive ? 1.0 : 0.7, y: this.p1 && !this.reducedMotionActive ? 1.0 : 0.7 })
        .animation(this.reducedMotionActive ? { duration: 0 } : { duration: 1500, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })
    }
    .width(this.orbSize)
    .height(this.orbSize)
  }
}

@Component
export struct TideProgressOrb {
  @Prop orbSize: number = 22;
  @Prop @Watch('redraw') progress: number = 0.48;
  @StorageProp('scheme') @Watch('redraw') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') @Watch('onRmChange') reducedMotionActive: boolean = false;
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private phase: number = 0;
  private timer: number = -1;
  private canvasReady: boolean = false;

  aboutToAppear(): void { this.syncLoop(); }
  aboutToDisappear(): void { this.stopLoop(); }

  onRmChange(_name: string): void {
    this.syncLoop();
    this.redraw('');
  }

  private stopLoop(): void {
    if (this.timer !== -1) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private syncLoop(): void {
    this.stopLoop();
    if (this.reducedMotionActive) { return; }
    this.timer = setInterval((): void => {
      this.phase += 0.18;
      this.redraw('');
    }, 40);
  }

  private drawWave(w: number, h: number, baseLevel: number, amp: number, freq: number, shift: number, color: string, alpha: number): void {
    const c: CanvasRenderingContext2D = this.ctx;
    c.beginPath();
    c.moveTo(0, h);
    for (let x: number = 0; x <= w; x += 2) {
      const tilt: number = ((x / w) - 0.5) * (this.reducedMotionActive ? 0 : Math.sin(this.phase * 0.5) * 1.8);
      const y: number = baseLevel + Math.sin((x / w) * Math.PI * 2 * freq + shift) * amp + tilt;
      c.lineTo(x, y);
    }
    c.lineTo(w, h);
    c.closePath();
    c.globalAlpha = alpha;
    c.fillStyle = color;
    c.fill();
    c.globalAlpha = 1;
  }

  private redraw(_name: string): void {
    if (!this.canvasReady) { return; }
    const s: number = this.orbSize;
    const r: number = s / 2;
    const c: CanvasRenderingContext2D = this.ctx;
    c.clearRect(0, 0, s, s);
    c.save();
    c.beginPath();
    c.arc(r, r, r - 1, 0, Math.PI * 2);
    c.clip();
    c.fillStyle = this.scheme.accentSoft;
    c.fillRect(0, 0, s, s);
    const clamped: number = Math.max(0.22, Math.min(0.86, this.progress));
    const level: number = s * (1 - clamped);
    const amp: number = this.reducedMotionActive ? 0.9 : (1.5 + clamped * 1.2);
    this.drawWave(s, s, level + 1.2, amp * 0.85, 1.4, this.phase * 0.85 + 1.4, this.scheme.okAccent, 0.55);
    this.drawWave(s, s, level, amp, 1.1, this.phase, this.scheme.accent, 0.9);
    c.restore();
    c.beginPath();
    c.arc(r, r, r - 1, 0, Math.PI * 2);
    c.strokeStyle = this.scheme.glassBorderTop;
    c.lineWidth = 1.1;
    c.stroke();
  }

  build() {
    Canvas(this.ctx)
      .width(this.orbSize)
      .height(this.orbSize)
      .onReady((): void => {
        this.canvasReady = true;
        this.redraw('');
      })
  }
}

@Component
export struct CopyMorphBtn {
  @Prop content: string = '';
  @Prop darkSurface: boolean = false;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  onCopied: () => void = (): void => {};
  @State private copied: boolean = false;
  private resetTimer: number = -1;

  aboutToDisappear(): void {
    if (this.resetTimer !== -1) {
      clearTimeout(this.resetTimer);
      this.resetTimer = -1;
    }
  }

  private doCopy(): void {
    if (this.content === '') { return; }
    copyPlainText(this.content);
    if (this.reducedMotionActive) {
      this.copied = true;
    } else {
      this.getUIContext().animateTo({ duration: ThemeTokens.MS_STD, curve: ThemeTokens.SPRING_FLUID }, () => {
        this.copied = true;
      });
    }
    this.onCopied();
    if (this.resetTimer !== -1) { clearTimeout(this.resetTimer); }
    this.resetTimer = setTimeout((): void => {
      this.resetTimer = -1;
      this.copied = false;
    }, 1600);
  }

  private idleColor(): string {
    return this.darkSurface ? '#A1A1AA' : this.scheme.textMid;
  }

  private okColor(): string {
    return this.darkSurface ? '#34D399' : this.scheme.okAccent;
  }

  build() {
    Row({ space: 4 }) {
      Stack({ alignContent: Alignment.Center }) {
        Shape() {
          Path()
            .commands('M5 4 L10.5 4 A1 1 0 0 1 11.5 5 L11.5 11.5 A1 1 0 0 1 10.5 12.5 L5 12.5 A1 1 0 0 1 4 11.5 L4 5 A1 1 0 0 1 5 4 Z M3 10 L2.5 10 A1 1 0 0 1 1.5 9 L1.5 2.5 A1 1 0 0 1 2.5 1.5 L8 1.5')
            .fill(Color.Transparent)
            .stroke(this.idleColor())
            .strokeWidth(1.2)
            .strokeLineCap(LineCapStyle.Round)
            .strokeLineJoin(LineJoinStyle.Round)
        }
        .width(13)
        .height(13)
        .viewPort({ x: 0, y: 0, width: 13, height: 14 })
        .opacity(this.copied ? 0 : 1)
        .scale({ x: this.copied ? 0.5 : 1, y: this.copied ? 0.5 : 1 })

        Shape() {
          Path()
            .commands('M2 7.5 L5.5 11 L12 3.5')
            .fill(Color.Transparent)
            .stroke(this.okColor())
            .strokeWidth(1.8)
            .strokeLineCap(LineCapStyle.Round)
            .strokeLineJoin(LineJoinStyle.Round)
        }
        .width(13)
        .height(13)
        .viewPort({ x: 0, y: 0, width: 14, height: 14 })
        .opacity(this.copied ? 1 : 0)
        .scale({ x: this.copied ? 1 : 0.4, y: this.copied ? 1 : 0.4 })
      }
      .width(14)
      .height(14)
      .animation({ duration: this.reducedMotionActive ? 0 : ThemeTokens.MS_STD, curve: ThemeTokens.EASE_SPRING })

      Stack() {
        Text('复制')
          .fontSize(11.5)
          .fontColor(this.idleColor())
          .opacity(this.copied ? 0 : 1)
          .translate({ y: this.copied ? -9 : 0 })
        Text('已复制')
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.okColor())
          .opacity(this.copied ? 1 : 0)
          .translate({ y: this.copied ? 0 : 9 })
      }
      .clip(true)
      .animation({ duration: this.reducedMotionActive ? 0 : ThemeTokens.MS_STD, curve: ThemeTokens.EASE })
    }
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .borderRadius(999)
    .backgroundColor(this.darkSurface ? '#1FFFFFFF' : this.scheme.glassBgStrong)
    .onClick((): void => { this.doCopy(); })
  }
}

@Component
export struct InkSwitch {
  @Prop checked: boolean = false;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  onToggle: (next: boolean) => void = (_n: boolean): void => {};
  @State private splash: number = 0;
  @State private squash: boolean = false;
  private timer: number = -1;

  aboutToDisappear(): void {
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  private fireSplash(): void {
    if (this.reducedMotionActive) { return; }
    this.splash = 0;
    this.squash = true;
    this.getUIContext().animateTo({ duration: ThemeTokens.MS_SPRING, curve: ThemeTokens.EASE }, () => {
      this.splash = 1;
    });
    if (this.timer !== -1) { clearTimeout(this.timer); }
    this.timer = setTimeout((): void => {
      this.squash = false;
      this.splash = 0;
      this.timer = -1;
    }, 340);
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Stack() {
        Row().width(48).height(28).borderRadius(14).backgroundColor(this.scheme.glassRail)
        Circle().width(56).height(56)
          .fill(this.scheme.accent)
          .scale({ x: this.checked ? 1.15 : 0.0, y: this.checked ? 1.15 : 0.0 })
          .opacity(this.checked ? 1 : 0)
          .position({ x: this.checked ? -4 : -14, y: -14 })
          .animation({ duration: this.reducedMotionActive ? 0 : ThemeTokens.MS_STD, curve: ThemeTokens.EASE })
      }
      .width(48)
      .height(28)
      .borderRadius(14)
      .clip(true)
      .border({ width: ThemeTokens.BORDER_W, color: this.checked ? this.scheme.accent : this.scheme.glassBorder })

      if (this.splash > 0 && !this.reducedMotionActive) {
        Circle().width(4).height(4).fill(this.scheme.accent)
          .opacity(1 - this.splash)
          .position({ x: 34 + this.splash * 12, y: 8 - this.splash * 10 })
        Circle().width(3).height(3).fill(this.scheme.okAccent)
          .opacity(1 - this.splash)
          .position({ x: 38 + this.splash * 14, y: 14 + this.splash * 2 })
        Circle().width(3.5).height(3.5).fill(this.scheme.accent)
          .opacity(1 - this.splash)
          .position({ x: 32 + this.splash * 10, y: 20 + this.splash * 9 })
      }

      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(this.checked ? 6 : 4)
          .height(this.checked ? 6 : 4)
          .fill(this.checked ? this.scheme.accent : this.scheme.textLow)
          .opacity(this.checked ? 0.9 : 0.4)
      }
      .width(22)
      .height(22)
      .borderRadius(11)
      .backgroundColor(this.checked ? this.scheme.onAccent : '#FFFFFF')
      .shadow({ radius: 6, color: '#26000000', offsetY: 2 })
      .scale({ x: this.squash ? 1.18 : 1.0, y: this.squash ? 0.86 : 1.0 })
      .translate({ x: this.checked ? 23 : 3 })
      .animation({ duration: this.reducedMotionActive ? 0 : ThemeTokens.MS_SPRING, curve: ThemeTokens.SPRING_FLUID })
    }
    .width(48)
    .height(28)
    .onClick((): void => {
      const next: boolean = !this.checked;
      if (next) { this.fireSplash(); }
      this.onToggle(next);
    })
  }
}
