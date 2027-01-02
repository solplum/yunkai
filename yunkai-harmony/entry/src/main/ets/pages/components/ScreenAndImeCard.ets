import { SkinScheme } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';

@Component
export struct ScreenAndImeCard {
  @Prop scheme: SkinScheme;
  @Link imeSecurityMode: string;
  @Link hdcDirectEndpoint: string;
  @Prop directProbeStatus: string = '';
  @Prop directProbing: boolean = false;
  @Link relayUrl: string;
  @Link relayToken: string;
  @Link screenBlacklistRaw: string;
  @Prop unknownLockCount: number = 0;
  onSelectMode: (mode: string) => void = () => {};
  onProbeDirect: () => void = () => {};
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

      Text('本机无线调试端口（免电脑直连，可选）').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      Row({ space: 8 }) {
        TextInput({ text: this.hdcDirectEndpoint, placeholder: '例如 36157 或 127.0.0.1:36157' })
          .type(InputType.Normal)
          .layoutWeight(1)
          .backgroundColor(this.scheme.glassBgStrong)
          .fontColor(this.scheme.textHi)
          .placeholderColor(this.scheme.textLow)
          .borderRadius(12)
          .onChange((v: string) => { this.hdcDirectEndpoint = v; this.onAutoSave(); })

        Button(this.directProbing ? '连接中…' : '测试直连')
          .fontSize(12)
          .height(36)
          .padding({ left: 12, right: 12 })
          .enabled(!this.directProbing)
          .fontColor(this.scheme.accent)
          .backgroundColor(this.scheme.glassBgStrong)
          .borderRadius(12)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.accent })
          .onClick(() => { this.onProbeDirect(); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.directProbeStatus !== '') {
        Text(this.directProbeStatus)
          .fontSize(11.5)
          .fontColor(this.directProbeStatus.startsWith('直连就绪') ? this.scheme.accent : '#FF9F0A')
          .width('100%')
      }

      Text('开启系统无线调试后填入端口即可脱离电脑执行读屏与点击；首次连接请在系统弹窗点击「始终信任」。私钥经 HUKS AES-GCM 加密存储。')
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

      Text('当前为全自动自主执行模式：默认放开应用读取、输入与跨应用执行，无敏感页中断与崩溃锁死；仅纯黑空帧跳过本地 OCR。')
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
