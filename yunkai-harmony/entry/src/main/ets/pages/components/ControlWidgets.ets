import { SkinScheme, ARCHITECTURAL_LIGHT } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';

export class LeafTabOption {
  value: string = '';
  label: string = '';
  constructor(value: string, label: string) {
    this.value = value;
    this.label = label;
  }
}

export class PlanPickerOption {
  value: string = '';
  title: string = '';
  subtitle: string = '';
  swatchBg: string = '';
  swatchAccent: string = '';
  swatchCard: string = '';
  constructor(value: string, title: string, subtitle: string, swatchBg: string, swatchAccent: string, swatchCard: string) {
    this.value = value;
    this.title = title;
    this.subtitle = subtitle;
    this.swatchBg = swatchBg;
    this.swatchAccent = swatchAccent;
    this.swatchCard = swatchCard;
  }
}

@Component
export struct LeafTabs {
  @Prop options: LeafTabOption[] = [];
  @Prop selected: string = '';
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  onSelect: (val: string) => void = (_v: string): void => {};
  @State private trackW: number = 0;

  private activeIdx(): number {
    for (let i: number = 0; i < this.options.length; i++) {
      if (this.options[i].value === this.selected) { return i; }
    }
    return 0;
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.trackW > 0 && this.options.length > 0) {
        Column()
          .width((this.trackW - 6) / this.options.length)
          .height(30)
          .borderRadius(15)
          .backgroundColor(this.scheme.glassBgStrong)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderTop })
          .shadow({ radius: 6, color: '#1A000000', offsetY: 1 })
          .translate({ x: 3 + this.activeIdx() * ((this.trackW - 6) / this.options.length) })
          .animation(this.reducedMotionActive ? { duration: 0 } : { duration: ThemeTokens.MS_STD, curve: ThemeTokens.SPRING_CRISP })
      }
      Row() {
        ForEach(this.options, (opt: LeafTabOption) => {
          Text(opt.label)
            .fontSize(12)
            .fontWeight(opt.value === this.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(opt.value === this.selected ? this.scheme.textHi : this.scheme.textMid)
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .height(36)
            .layoutWeight(1)
            .onClick(() => { this.onSelect(opt.value); })
        }, (opt: LeafTabOption) => opt.value)
      }
      .width('100%')
    }
    .width('100%')
    .height(36)
    .borderRadius(18)
    .backgroundColor(this.scheme.glassRail)
    .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
    .onAreaChange((_o: Area, n: Area) => { this.trackW = Number(n.width); })
  }
}

@Component
export struct PlanPicker {
  @Prop options: PlanPickerOption[] = [];
  @Prop selected: string = '';
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  onSelect: (val: string) => void = (_v: string): void => {};
  @State private rowW: number = 0;

  private activeIndex(): number {
    for (let i: number = 0; i < this.options.length; i++) {
      if (this.options[i].value === this.selected) { return i; }
    }
    return 0;
  }

  private cardWidth(): number {
    if (this.options.length === 0) { return 0; }
    return (this.rowW - 10 * (this.options.length - 1)) / this.options.length;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row({ space: 10 }) {
        ForEach(this.options, (opt: PlanPickerOption) => {
          Column({ space: 8 }) {
            Stack({ alignContent: Alignment.TopEnd }) {
              Column()
                .width('100%')
                .height(44)
                .borderRadius(10)
                .backgroundColor(opt.swatchBg)
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              Column()
                .width('56%')
                .height(16)
                .borderRadius(6)
                .backgroundColor(opt.swatchCard)
                .position({ x: 8, y: 18 })
              Circle()
                .width(14)
                .height(14)
                .fill(opt.swatchAccent)
                .position({ x: 10, y: 8 })
              if (opt.value === this.selected) {
                Text('✓')
                  .fontSize(9.5)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.scheme.onAccent)
                  .width(16)
                  .height(16)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .backgroundColor(this.scheme.accent)
                  .margin({ top: 5, right: 5 })
              }
            }
            .width('100%')
            .height(44)
            .borderRadius(10)
            .clip(true)

            Column({ space: 2 }) {
              Text(opt.title)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.scheme.textHi)
                .fontFamily(ThemeTokens.FONT_SORA)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(opt.subtitle)
                .fontSize(10.5)
                .fontColor(this.scheme.textLow)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .layoutWeight(1)
          .padding(10)
          .borderRadius(14)
          .backgroundColor(opt.value === this.selected ? this.scheme.glassBgStrong : this.scheme.glassBg)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
          .onClick(() => { this.onSelect(opt.value); })
        }, (opt: PlanPickerOption) => `${opt.value}_${opt.title}_${opt.subtitle}_${opt.swatchBg}_${opt.swatchAccent}_${opt.swatchCard}_${opt.value === this.selected ? 1 : 0}`)
      }
      .width('100%')
      .onAreaChange((_o: Area, n: Area) => { this.rowW = Number(n.width); })

      if (this.rowW > 0 && this.options.length > 0 && this.options.length <= 3) {
        Column()
          .width(this.cardWidth())
          .height('100%')
          .borderRadius(14)
          .border({ width: 1.5, color: this.scheme.accent })
          .hitTestBehavior(HitTestMode.None)
          .translate({ x: this.activeIndex() * (this.cardWidth() + 10) })
          .animation(this.reducedMotionActive ? { duration: 0 } : { duration: ThemeTokens.MS_SPRING, curve: ThemeTokens.SPRING_CRISP })
      }
    }
    .width('100%')
    .height(104)
  }
}

@Component
export struct FluentTeachingPopover {
  @Prop title: string = '';
  @Prop bodyText: string = '';
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onDismiss: () => void = (): void => {};

  build() {
    Row({ space: 10 }) {
      Column().width(2).height(30).borderRadius(1).backgroundColor(this.scheme.accent)
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.scheme.textHi)
          .fontFamily(ThemeTokens.FONT_SORA)
        Text(this.bodyText)
          .fontSize(11)
          .lineHeight(16)
          .fontColor(this.scheme.textMid)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('✕')
        .fontSize(12)
        .fontColor(this.scheme.textLow)
        .padding(6)
        .onClick(() => { this.onDismiss(); })
    }
    .width('100%')
    .padding({ left: 12, right: 8, top: 10, bottom: 10 })
    .borderRadius(14)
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

@Component
export struct FluentToastHost {
  @StorageProp('fluentToastMsg') msg: string = '';
  @StorageProp('fluentToastSeq') @Watch('onSeq') seq: number = 0;
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State private visible: boolean = false;
  @State private shownMsg: string = '';
  private hideTimer: number = -1;

  aboutToDisappear(): void {
    if (this.hideTimer !== -1) {
      clearTimeout(this.hideTimer);
      this.hideTimer = -1;
    }
  }

  onSeq(_name: string): void {
    if (this.msg === '') { return; }
    this.shownMsg = this.msg;
    this.visible = true;
    if (this.hideTimer !== -1) {
      clearTimeout(this.hideTimer);
    }
    this.hideTimer = setTimeout((): void => {
      this.hideTimer = -1;
      this.visible = false;
    }, 2200);
  }

  build() {
    if (this.visible && this.shownMsg !== '') {
      Column() {
        Row({ space: 6 }) {
          Circle().width(5.5).height(5.5).fill(this.scheme.accent)
          Text(this.shownMsg)
            .fontSize(12.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily(ThemeTokens.FONT_SORA)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .padding({ left: 14, right: 16, top: 8, bottom: 8 })
        .borderRadius(999)
        .backgroundColor(this.scheme.glassBgStrong)
        .backdropBlur(ThemeTokens.BLUR_DOCK)
        .border({
          width: ThemeTokens.BORDER_W,
          color: {
            top: this.scheme.glassBorderTop,
            left: this.scheme.glassBorder,
            right: this.scheme.glassBorder,
            bottom: this.scheme.glassBorderSubtle
          }
        })
        .shadow({ radius: 18, color: '#26000000', offsetY: 4 })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: this.statusBarH + 54 })
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.None)
      .transition(
        this.reducedMotionActive
          ? TransitionEffect.IDENTITY
          : TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -10 }))
              .animation({ duration: ThemeTokens.MS_STD, curve: ThemeTokens.EASE })
      )
    }
  }
}
