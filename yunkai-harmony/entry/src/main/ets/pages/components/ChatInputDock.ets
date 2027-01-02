import { SkinScheme, ARCHITECTURAL_LIGHT } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';
import { PaperPlaneSendBtn, VectorPlusBtn } from './MicroWidgets';

export class DockPickedItem {
  uri: string = '';
  name: string = '';
  isImage: boolean = false;
  constructor(uri: string, name: string, isImage: boolean) {
    this.uri = uri;
    this.name = name;
    this.isImage = isImage;
  }
}

@Component
export struct ChatInputDock {
  @Link input: string;
  @Prop loading: boolean = false;
  @Prop queued: string = '';
  @Prop picked: DockPickedItem[] = [];
  @Link showAttach: boolean;
  @Prop navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  onSend: () => void = (): void => {};
  onStop: () => void = (): void => {};
  onSendQueuedNow: () => void = (): void => {};
  onClearQueued: () => void = (): void => {};
  onRemovePicked: (uri: string) => void = (_u: string): void => {};
  onPickImages: () => void = (): void => {};
  onPickFile: () => void = (): void => {};

  @Builder
  private attachRow(label: string, cb: () => void) {
    Row() {
      Text(label)
        .fontSize(15)
        .fontColor(this.scheme.textHi)
    }
    .width('100%')
    .height(50)
    .padding({ left: 20, right: 20 })
    .onClick(cb)
  }

  build() {
    Column() {
      if (this.picked.length > 0) {
        Row({ space: 8 }) {
          ForEach(this.picked, (it: DockPickedItem) => {
            if (it.isImage) {
              Stack() {
                Image(it.uri)
                  .width(52)
                  .height(52)
                  .borderRadius(10)
                  .objectFit(ImageFit.Cover)
                Text('✕')
                  .fontSize(10)
                  .fontColor(Color.White)
                  .width(16)
                  .height(16)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .backgroundColor('#AA000000')
                  .position({ x: 34, y: 0 })
              }
              .width(52)
              .height(52)
              .borderRadius(10)
              .backgroundColor(this.scheme.glassBgStrong)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
              .onClick(() => { this.onRemovePicked(it.uri); })
            } else {
              Row({ space: 8 }) {
                Text(it.name.substring(it.name.lastIndexOf('.') + 1).substring(0, 4).toUpperCase())
                  .fontSize(10)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.scheme.textHi)
                  .width(34)
                  .height(34)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .backgroundColor(this.scheme.glassRail)
                Text(it.name)
                  .fontSize(12)
                  .fontColor(this.scheme.textHi)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 110 })
                Text('✕')
                  .fontSize(12)
                  .fontColor(this.scheme.textLow)
              }
              .height(52)
              .padding({ left: 9, right: 9 })
              .alignItems(VerticalAlign.Center)
              .borderRadius(10)
              .backgroundColor(this.scheme.glassBgStrong)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
              .onClick(() => { this.onRemovePicked(it.uri); })
            }
          }, (it: DockPickedItem) => it.uri)
        }
        .width('100%')
        .padding({ bottom: 8 })
      }

      if (this.queued !== '') {
        Row({ space: 8 }) {
          Text('已排队：' + this.queued)
            .fontSize(12)
            .fontColor(this.scheme.textMid)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text('立即')
            .fontSize(13)
            .fontColor(this.scheme.accent)
            .onClick(() => { this.onSendQueuedNow(); })
          Text('✕')
            .fontSize(13)
            .fontColor(this.scheme.textLow)
            .onClick(() => { this.onClearQueued(); })
        }
        .width('100%')
        .padding({ bottom: 6 })
      }

      Column() {
        Row({ space: 10 }) {
          VectorPlusBtn({
            disabled: this.loading,
            rotated: this.showAttach,
            onTap: (): void => { this.showAttach = !this.showAttach; }
          })

          TextInput({ text: this.input, placeholder: '问我任何问题…' })
            .type(InputType.Normal)
            .layoutWeight(1)
            .height(40)
            .backgroundColor(Color.Transparent)
            .fontColor(this.scheme.textHi)
            .placeholderColor(this.scheme.textLow)
            .fontSize(14)
            .padding({ left: 10, right: 8 })
            .onChange((v: string) => { this.input = v; })
            .onSubmit(() => { this.onSend(); })

          PaperPlaneSendBtn({
            hasText: this.input.trim().length > 0,
            isLoading: this.loading,
            onSend: (): void => { this.onSend(); },
            onStop: (): void => { this.onStop(); }
          })
        }
        .width('100%')
        .padding({ left: 6, right: 6, top: 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)

        if (this.showAttach) {
          Column({ space: 2 }) {
            this.attachRow('相册', (): void => { this.showAttach = false; this.onPickImages(); })
            this.attachRow('文件', (): void => { this.showAttach = false; this.onPickFile(); })
          }
          .width('100%')
          .padding({ left: 6, right: 6, bottom: 6 })
          .transition(
            this.reducedMotionActive
              ? TransitionEffect.IDENTITY
              : TransitionEffect.OPACITY.animation({ curve: ThemeTokens.EASE, duration: ThemeTokens.MS_STD })
          )
        }
      }
      .width('100%')
      .backgroundColor(this.scheme.glassBgStrong)
      .backdropBlur(ThemeTokens.BLUR_DOCK)
      .borderRadius(this.showAttach ? 24 : ThemeTokens.R_DOCK)
      .border({
        width: ThemeTokens.BORDER_W,
        color: {
          top: this.scheme.glassBorderTop,
          bottom: this.scheme.glassBorder,
          left: this.scheme.glassBorder,
          right: this.scheme.glassBorder
        }
      })
      .shadow({ radius: 24, color: '#24000000', offsetY: 8 })
      .animation(this.reducedMotionActive ? { duration: 0 } : { duration: ThemeTokens.MS_STD, curve: ThemeTokens.EASE })
    }
    .margin({ left: 14, right: 14, bottom: this.navBarH + 22 })
  }
}
