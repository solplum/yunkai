import { SkinScheme } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';

@Component
export struct ScreenAndImeCard {
  @Prop scheme: SkinScheme;
  @Link imeSecurityMode: string;
  onSelectMode: (mode: string) => void = () => {};

  build() {
    Column({ space: 10 }) {
      Text('屏幕感知与云开输入法').fontSize(16).fontColor(this.scheme.textMid).width('100%')

      Row({ space: 8 }) {
        Text('输入法安全模式').fontSize(15).fontColor(this.scheme.textHi)
        Blank()
        Button('基础 BASIC')
          .fontSize(12)
          .height(30)
          .padding({ left: 10, right: 10 })
          .fontColor(this.imeSecurityMode !== 'FULL' ? this.scheme.accent : this.scheme.textHi)
          .backgroundColor(this.imeSecurityMode !== 'FULL' ? this.scheme.glassBgStrong : this.scheme.glassBg)
          .borderRadius(15)
          .border({
            width: ThemeTokens.BORDER_W,
            color: this.imeSecurityMode !== 'FULL' ? this.scheme.accent : this.scheme.glassBorder
          })
          .onClick(() => { this.onSelectMode('BASIC'); })

        Button('完整 FULL')
          .fontSize(12)
          .height(30)
          .padding({ left: 10, right: 10 })
          .fontColor(this.imeSecurityMode === 'FULL' ? this.scheme.accent : this.scheme.textHi)
          .backgroundColor(this.imeSecurityMode === 'FULL' ? this.scheme.glassBgStrong : this.scheme.glassBg)
          .borderRadius(15)
          .border({
            width: ThemeTokens.BORDER_W,
            color: this.imeSecurityMode === 'FULL' ? this.scheme.accent : this.scheme.glassBorder
          })
          .onClick(() => { this.onSelectMode('FULL'); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('基础模式仅响应按键与顶栏唤起，禁止后台自动输入；完整模式允许在非密码/非验证码框内免剪贴板写入中文、Emoji 与多行文本。')
        .fontSize(11.5)
        .fontColor(this.scheme.textLow)
        .width('100%')

      Text('隐私三态闸门：录屏触发隐私场景、黑屏或敏感文本时默认阻断并转人工接管，绝不将未验纯截图发给视觉模型。')
        .fontSize(11.5)
        .fontColor(this.scheme.textLow)
        .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .borderRadius(ThemeTokens.R_CARD)
    .backgroundColor(this.scheme.glassBg)
    .backdropBlur(ThemeTokens.BLUR_CARD)
    .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
    .shadow({ radius: 28, color: '#40000000', offsetY: 8 })
    .width('100%')
  }
}
