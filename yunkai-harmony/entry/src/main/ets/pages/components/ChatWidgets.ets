import { LoopEvent } from '../../service/AgentLoop';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../../theme/Schemes';
import { contrastRatioHex } from '../../theme/ThemeColorMath';
import { ThemeTokens } from '../../theme/ThemeTokens';
import { BreathOrb, TideProgressOrb, CopyMorphBtn } from './MicroWidgets';

function formatStepLabel(e: LoopEvent): string {
  if (e.kind === 'tool_start') { return `调用 ${e.toolName}…`; }
  if (e.kind === 'tool_done') {
    const d: string = e.detail !== '' ? ' ' + e.detail.substring(0, 40) : '';
    return `完成${d}`;
  }
  if (e.kind === 'answer') { return '整理回答…'; }
  if (e.kind === 'limit') { return '已达步数上限'; }
  return e.kind;
}

@Component
export struct FluentAccordion {
  @Prop title: string = '';
  @Prop bodyText: string = '';
  @Prop initiallyExpanded: boolean = false;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State private expanded: boolean = false;

  aboutToAppear(): void {
    this.expanded = this.initiallyExpanded;
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Text('▸')
          .fontSize(11)
          .fontColor(this.scheme.accent)
          .rotate({ angle: this.expanded ? 90 : 0 })
          .animation(this.reducedMotionActive ? { duration: 0 } : { duration: ThemeTokens.MS_STD, curve: ThemeTokens.SPRING_CRISP })
        Text(this.title)
          .fontSize(12)
          .fontColor(this.scheme.textMid)
          .fontFamily(ThemeTokens.FONT_SORA)
      }
      .padding({ left: 10, right: 12, top: 5, bottom: 5 })
      .borderRadius(999)
      .backgroundColor(this.scheme.glassBg)
      .border({
        width: ThemeTokens.BORDER_W,
        color: {
          top: this.scheme.glassBorderTop,
          left: this.scheme.glassBorder,
          right: this.scheme.glassBorder,
          bottom: this.scheme.glassBorderSubtle
        }
      })
      .onClick(() => {
        if (this.reducedMotionActive) {
          this.expanded = !this.expanded;
          return;
        }
        this.getUIContext().animateTo({ duration: ThemeTokens.MS_STD, curve: ThemeTokens.EASE }, () => {
          this.expanded = !this.expanded;
        });
      })

      if (this.expanded) {
        Text(this.bodyText)
          .fontSize(12)
          .lineHeight(18)
          .fontColor(this.scheme.textMid)
          .padding({ left: 12, right: 8, top: 2, bottom: 4 })
          .border({ width: { left: 1.5 }, color: this.scheme.glassRail })
          .width('100%')
          .transition(
            this.reducedMotionActive
              ? TransitionEffect.IDENTITY
              : TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -4 }))
                  .animation({ duration: ThemeTokens.MS_STD, curve: ThemeTokens.EASE })
          )
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ bottom: 4 })
  }
}

@Component
export struct StrokeChecklistBadge {
  @Prop @Watch('redraw') completed: boolean = false;
  @Prop active: boolean = false;
  @StorageProp('scheme') @Watch('redraw') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State private popScale: number = 1;
  private popTimer: number = -1;
  private canvasReady: boolean = false;
  private checkCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private redraw(_name: string): void {
    if (!this.canvasReady || !this.completed) { return; }
    const ctx: CanvasRenderingContext2D = this.checkCtx;
    const darkInk: number = contrastRatioHex('#0B0B0D', this.scheme.okAccent);
    const lightInk: number = contrastRatioHex('#FFFFFF', this.scheme.okAccent);
    ctx.clearRect(0, 0, 10, 10);
    ctx.strokeStyle = darkInk >= lightInk ? '#0B0B0D' : '#FFFFFF';
    ctx.lineWidth = 1.65;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(1.8, 5.2);
    ctx.lineTo(4.2, 7.6);
    ctx.lineTo(8.3, 2.5);
    ctx.stroke();
  }

  aboutToAppear(): void {
    if (this.completed && !this.reducedMotionActive) {
      this.popScale = 0.7;
      this.getUIContext().animateTo({ duration: 150, curve: ThemeTokens.EASE_SPRING }, () => {
        this.popScale = 1.15;
      });
      this.popTimer = setTimeout((): void => {
        this.popTimer = -1;
        this.getUIContext().animateTo({ duration: 140, curve: ThemeTokens.SPRING_CRISP }, () => {
          this.popScale = 1;
        });
      }, 150);
    }
  }

  aboutToDisappear(): void {
    if (this.popTimer !== -1) {
      clearTimeout(this.popTimer);
      this.popTimer = -1;
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.completed) {
        Circle()
          .width(16)
          .height(16)
          .fill(this.scheme.okAccent)
          .scale({ x: this.popScale, y: this.popScale })
        Canvas(this.checkCtx)
          .width(10)
          .height(10)
          .onReady((): void => {
            this.canvasReady = true;
            this.redraw('');
          })
      } else if (this.active) {
        Circle().width(12).height(12).fill(this.scheme.accentSoft)
        Circle().width(7).height(7).fill(this.scheme.accent)
      } else {
        Circle().width(7).height(7).fill(this.scheme.glassRail)
          .border({ width: 1, color: this.scheme.glassBorderSubtle })
      }
    }
    .width(18)
    .height(18)
  }
}

@Component
export struct StepTrackTimeline {
  @Prop timeline: LoopEvent[] = [];
  @Prop thinking: string = '';
  @Prop steps: number = 0;
  @Prop failed: boolean = false;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onCancel: () => void = (): void => {};

  private progressFrac(): number {
    if (this.timeline.length === 0) { return 0.25; }
    let done: number = 0;
    for (let i: number = 0; i < this.timeline.length; i++) {
      if (this.timeline[i].kind === 'tool_done') { done++; }
    }
    return Math.min(0.86, 0.25 + done / (this.timeline.length + 1) * 0.65);
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        if (this.failed) {
          Circle().width(10).height(10).fill(this.scheme.warnAccent)
        } else if (this.steps >= 1) {
          TideProgressOrb({ orbSize: 20, progress: this.progressFrac() })
        } else {
          BreathOrb({ orbSize: 20 })
        }
        Text(this.failed ? '已停止（过程保留）' : (this.steps >= 1 ? `执行中 · ${this.steps} 步` : '思考中…'))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.scheme.textHi)
          .fontFamily(ThemeTokens.FONT_SORA)
          .layoutWeight(1)
        Button('取消')
          .fontSize(12)
          .height(28)
          .padding({ left: 12, right: 12 })
          .fontColor(this.scheme.textHi)
          .backgroundColor(this.scheme.glassBgStrong)
          .borderRadius(14)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
          .onClick(() => { this.onCancel(); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.timeline.length > 0) {
        Column({ space: 0 }) {
          ForEach(this.timeline, (e: LoopEvent, idx: number) => {
            Row({ space: 10 }) {
              Column() {
                StrokeChecklistBadge({
                  completed: e.kind === 'tool_done',
                  active: !this.failed && idx === this.timeline.length - 1 && e.kind !== 'tool_done'
                })
                if (idx < this.timeline.length - 1) {
                  Column()
                    .width(1.5)
                    .height(14)
                    .backgroundColor(e.kind === 'tool_done' ? this.scheme.okAccent : this.scheme.glassRail)
                }
              }
              .width(18)
              .alignItems(HorizontalAlign.Center)

              Text(formatStepLabel(e))
                .fontSize(12.5)
                .fontColor(e.kind === 'tool_done' ? this.scheme.okAccent : this.scheme.textMid)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
                .padding({ bottom: idx < this.timeline.length - 1 ? 8 : 0 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (e: LoopEvent, idx: number) => `tl_${idx}_${e.kind}`)
        }
        .width('100%')
      }

      if (this.thinking !== '') {
        Text(this.thinking.length > 600 ? '…' + this.thinking.substring(this.thinking.length - 600) : this.thinking)
          .fontSize(11.5)
          .lineHeight(17)
          .fontColor(this.scheme.textMid)
          .opacity(0.82)
          .padding({ left: 10, top: 2 })
          .border({ width: { left: 1.5 }, color: this.scheme.glassRail })
          .width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .borderRadius(ThemeTokens.R_CARD)
    .backgroundColor(this.scheme.glassBg)
    .backdropBlur(ThemeTokens.BLUR_CARD)
    .border({
      width: ThemeTokens.BORDER_W,
      color: {
        top: this.scheme.glassBorderTop,
        left: this.scheme.glassBorder,
        right: this.scheme.glassBorder,
        bottom: this.scheme.glassBorderSubtle
      }
    })
    .shadow({ radius: 22, color: '#24000000', offsetY: 6 })
    .width('100%')
  }
}

@Component
export struct CanvasGeneratingCard {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;

  build() {
    Row({ space: 10 }) {
      TideProgressOrb({ orbSize: 20, progress: 0.56 })
      Text('画布生成中…')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.scheme.textMid)
        .fontFamily(ThemeTokens.FONT_SORA)
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .padding(14)
    .borderRadius(ThemeTokens.R_CARD)
    .backgroundColor(this.scheme.glassBg)
    .backdropBlur(ThemeTokens.BLUR_CARD)
    .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
  }
}

@Component
export struct MessageActionPill {
  @Prop content: string = '';
  @Prop allowEdit: boolean = false;
  @Prop allowDelete: boolean = false;
  @StorageProp('scheme') @Watch('redraw') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onEdit: () => void = (): void => {};
  onDelete: () => void = (): void => {};
  onCopied: () => void = (): void => {};
  private canvasReady: boolean = false;
  private editCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private redraw(_name: string): void {
    if (!this.canvasReady) { return; }
    const ctx: CanvasRenderingContext2D = this.editCtx;
    ctx.clearRect(0, 0, 12, 12);
    ctx.strokeStyle = this.scheme.textHi;
    ctx.lineWidth = 1.25;
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.beginPath();
    ctx.moveTo(7.8, 1.8);
    ctx.lineTo(10.2, 4.2);
    ctx.lineTo(4.2, 10.2);
    ctx.lineTo(1.8, 10.2);
    ctx.lineTo(1.8, 7.8);
    ctx.closePath();
    ctx.stroke();
  }

  build() {
    Row({ space: 4 }) {
      if (this.allowEdit) {
        Row({ space: 3 }) {
          Canvas(this.editCtx)
            .width(12)
            .height(12)
            .onReady((): void => {
              this.canvasReady = true;
              this.redraw('');
            })
          Text('编辑')
            .fontSize(11.5)
            .fontColor(this.scheme.textHi)
        }
        .padding({ left: 9, right: 9, top: 4, bottom: 4 })
        .borderRadius(999)
        .backgroundColor(this.scheme.glassRail)
        .onClick(() => { this.onEdit(); })
      }
      CopyMorphBtn({
        content: this.content,
        darkSurface: false,
        onCopied: (): void => { this.onCopied(); }
      })
      if (this.allowDelete) {
        Text('删除')
          .fontSize(11.5)
          .fontColor(this.scheme.errorAccent)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(999)
          .onClick(() => { this.onDelete(); })
      }
    }
    .padding({ left: 4, right: 4, top: 3, bottom: 3 })
    .borderRadius(999)
    .backgroundColor(this.scheme.glassBgStrong)
    .backdropBlur(ThemeTokens.BLUR_CARD)
    .border({
      width: ThemeTokens.BORDER_W,
      color: {
        top: this.scheme.glassBorderTop,
        left: this.scheme.glassBorder,
        right: this.scheme.glassBorder,
        bottom: this.scheme.glassBorderSubtle
      }
    })
  }
}
