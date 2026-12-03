import { SkinScheme } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';

@Component
export struct ScreenAndImeCard {
  @Prop scheme: SkinScheme;
  @Link imeSecurityMode: string;
  @Link relayUrl: string;
  @Link relayToken: string;
  @Link screenBlacklistRaw: string;
  @Prop unknownLockCount: number = 0;
  onSelectMode: (mode: string) => void = () => {};
  onAutoSave: () => void = () => {};
  onResolveUnknownLocks: () => void = () => {};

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

      Text('HDC Companion 中继地址（可选）').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.relayUrl, placeholder: 'http://127.0.0.1:18765' })
        .type(InputType.Normal)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .onChange((v: string) => { this.relayUrl = v; this.onAutoSave(); })

      Text('HDC Companion 密钥').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.relayToken, placeholder: 'Bearer token（HUKS 密文落盘）' })
        .type(InputType.Password)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .onChange((v: string) => { this.relayToken = v; this.onAutoSave(); })

      Text('敏感应用包名黑名单（逗号分隔）').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.screenBlacklistRaw, placeholder: '例如 com.example.bank,com.example.wallet' })
        .type(InputType.Normal)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .onChange((v: string) => { this.screenBlacklistRaw = v; this.onAutoSave(); })

      if (this.unknownLockCount > 0) {
        Row({ space: 8 }) {
          Text(`检测到 ${this.unknownLockCount} 条未确定写状态锁定`)
            .fontSize(12.5)
            .fontColor('#FF9F0A')
          Blank()
          Button('人工核销解锁')
            .fontSize(12)
            .height(30)
            .padding({ left: 10, right: 10 })
            .fontColor(this.scheme.accent)
            .backgroundColor(this.scheme.glassBgStrong)
            .borderRadius(15)
            .border({ width: ThemeTokens.BORDER_W, color: this.scheme.accent })
            .onClick(() => { this.onResolveUnknownLocks(); })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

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
