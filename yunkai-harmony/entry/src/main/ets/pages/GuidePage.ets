import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { FluentTeachingPopover } from './components/ControlWidgets';

class Chip {
  static readonly QUESTIONS: string[] =
    ['继续昨天的对话', '帮我写周报', '@eli5 讲讲黑洞'];
}

@Component
export struct GuidePage {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('themeTipDismissed') tipDismissed: boolean = false;
  onAsk: (question: string) => void = (_question: string): void => {};
  convCount: number = 0;

  private greeting(): string {
    const h: number = new Date().getHours();
    if (h >= 5 && h < 11) { return '早上好'; }
    if (h >= 11 && h < 18) { return '下午好'; }
    return '晚上好';
  }

  private subtitle(): string {
    const d = new Date();
    const weeks: string[] = ['日', '一', '二', '三', '四', '五', '六'];
    return `${d.getMonth() + 1}月${d.getDate()}日 · 周${weeks[d.getDay()]} · 已有 ${this.convCount} 次对话`;
  }

  build() {
    Column() {
      Column().width('100%').height('22%')

      Column({ space: 4 }) {
        Text(`${this.greeting()}，`)
          .fontSize(32)
          .fontWeight(FontWeight.Lighter)
          .fontColor(this.scheme.textHi)
          .fontFamily(ThemeTokens.FONT_SORA)
          .width('100%')
        Text('想聊点什么？')
          .fontSize(32)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.scheme.textHi)
          .fontFamily(ThemeTokens.FONT_SORA)
          .width('100%')
        Text(this.subtitle())
          .fontSize(12)
          .fontColor(this.scheme.textMid)
          .fontFeature('"tnum" 1')
          .width('100%')
          .margin({ top: 10 })
      }
      .width('100%')
      .padding({ left: 28, right: 28 })
      .alignItems(HorizontalAlign.Start)

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(Chip.QUESTIONS, (q: string) => {
          Text(q)
            .fontSize(12.5)
            .fontColor(this.scheme.textHi)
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
            .borderRadius(999)
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .margin({ right: 10, top: 6, bottom: 6 })
            .onClick(() => {
              this.onAsk(q);
            })
        }, (q: string) => q)
      }
      .width('100%')
      .padding({ left: 28, right: 28 })
      .margin({ top: 22 })

      if (!this.tipDismissed) {
        Column() {
          FluentTeachingPopover({
            title: '@theme 定制专属主题',
            bodyText: '试试发送「@theme 雾灰青釉护眼」，自动生成符合对比度护栏的浅深色主题。',
            onDismiss: (): void => {
              AppStorage.setOrCreate('themeTipDismissed', true);
            }
          })
        }
        .width('100%')
        .padding({ left: 28, right: 28 })
        .margin({ top: 18 })
      }
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
