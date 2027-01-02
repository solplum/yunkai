import { Want } from '@kit.AbilityKit';
import { InputMethodExtensionContext } from '@kit.IMEKit';
import {
  IME_STORAGE_ATTACHED,
  IME_STORAGE_EPOCH,
  IME_STORAGE_MODE,
  IME_STORAGE_SENSITIVE,
  IME_STORAGE_SYS_MODE,
  ImeBridge
} from '../ime/ImeBridge';
import { ImeTextInjector } from '../ime/ImeTextInjector';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { ThemeTokens } from '../theme/ThemeTokens';

const KEY_BAR_ROWS: string[][] = [
  ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
  ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
  ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
  ['z', 'x', 'c', 'v', 'b', 'n', 'm', '，', '。']
];

@Component
struct KeyCapButton {
  @Prop label: string = '';
  @Prop heightVp: number = 34;
  @Prop fontSizeVp: number = 14;
  @Prop bgHex: string = '#FFFFFF';
  @Prop fgHex: string = '#18181B';
  @Prop borderHex: string = '#1718181B';
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State private pressed: boolean = false;
  onPress: () => void = (): void => {};

  build() {
    Button(this.label)
      .width('100%')
      .height(this.heightVp)
      .fontSize(this.fontSizeVp)
      .fontFamily(ThemeTokens.FONT_SORA)
      .fontColor(this.fgHex)
      .backgroundColor(this.bgHex)
      .borderRadius(7)
      .border({ width: ThemeTokens.BORDER_W, color: this.borderHex })
      .padding(0)
      .scale({ x: this.pressed ? 0.94 : 1, y: this.pressed ? 0.94 : 1 })
      .animation(this.reducedMotionActive ? { duration: 0 } : { duration: ThemeTokens.MS_PRESS, curve: ThemeTokens.EASE_PRESS })
      .onTouch((ev: TouchEvent) => {
        if (this.reducedMotionActive) { return; }
        this.pressed = (ev.type === TouchType.Down);
      })
      .onClick(() => { this.onPress(); })
  }
}

@Entry
@Component
struct YunkaiKeyboard {
  @StorageProp(IME_STORAGE_MODE) imeMode: string = 'BASIC';
  @StorageProp(IME_STORAGE_SYS_MODE) systemImeMode: string = 'BASIC';
  @StorageProp(IME_STORAGE_SENSITIVE) sensitiveField: boolean = false;
  @StorageProp(IME_STORAGE_ATTACHED) attached: boolean = false;
  @StorageProp(IME_STORAGE_EPOCH) editorEpoch: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State launchStatus: string = '';

  private readonly userInjector: ImeTextInjector = new ImeTextInjector(ImeBridge.shared, true);

  private async openMainApp(): Promise<void> {
    if (this.systemImeMode !== 'FULL') {
      this.launchStatus = '系统基础模式禁止拉起应用';
      return;
    }
    try {
      const abilityCtx = getContext(this) as InputMethodExtensionContext;
      const want: Want = {
        bundleName: 'com.zhuolin.yunkai',
        abilityName: 'EntryAbility'
      };
      await abilityCtx.startAbility(want);
      this.launchStatus = '';
    } catch (_e) {
      this.launchStatus = '拉起云开失败，请从桌面打开';
    }
  }

  private async tapKey(ch: string): Promise<void> {
    await this.userInjector.injectText(ch, this.editorEpoch);
  }

  private async tapBackspace(): Promise<void> {
    const client = ImeBridge.shared.getClient();
    if (client !== null) {
      await client.deleteForward(1);
    }
  }

  private async tapEnter(): Promise<void> {
    const client = ImeBridge.shared.getClient();
    if (client !== null) {
      await client.sendKeyFunction(1);
    }
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text('云开 IME')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontFamily(ThemeTokens.FONT_SORA)
          .fontColor(this.scheme.textHi)
        Text(this.imeMode === 'FULL' ? 'FULL' : 'BASIC')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.imeMode === 'FULL' ? this.scheme.okAccent : this.scheme.textMid)
          .backgroundColor(this.scheme.glassRail)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(8)
        if (this.sensitiveField) {
          Text('密码/验证码盾: 禁自动注入')
            .fontSize(11)
            .fontColor(this.scheme.errorAccent)
            .backgroundColor(this.scheme.accentSoft)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
        } else if (this.launchStatus !== '') {
          Text(this.launchStatus)
            .fontSize(10.5)
            .fontColor(this.scheme.warnAccent)
        }
        Blank()
        if (this.systemImeMode === 'FULL') {
          Button('唤起云开')
            .height(26)
            .fontSize(11)
            .fontFamily(ThemeTokens.FONT_SORA)
            .backgroundColor(this.scheme.accent)
            .fontColor(this.scheme.onAccent)
            .borderRadius(13)
            .padding({ left: 10, right: 10 })
            .onClick(() => { this.openMainApp(); })
        }
        Button('收起')
          .height(26)
          .fontSize(11)
          .fontFamily(ThemeTokens.FONT_SORA)
          .backgroundColor(this.scheme.glassRail)
          .fontColor(this.scheme.textHi)
          .borderRadius(13)
          .padding({ left: 8, right: 8 })
          .onClick(() => { ImeBridge.shared.hidePanel(); })
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6 })

      ForEach(KEY_BAR_ROWS, (row: string[]) => {
        Row({ space: 4 }) {
          ForEach(row, (k: string) => {
            Row() {
              KeyCapButton({
                label: k,
                heightVp: 34,
                fontSizeVp: 14,
                bgHex: this.scheme.glassBg,
                fgHex: this.scheme.textHi,
                borderHex: this.scheme.glassBorderSubtle,
                onPress: (): void => { this.tapKey(k); }
              })
            }
            .layoutWeight(1)
          }, (k: string) => k)
        }
        .width('100%')
        .padding({ left: 6, right: 6 })
      }, (row: string[], idx: number) => `kr_${idx}`)

      Row({ space: 6 }) {
        Row() {
          KeyCapButton({
            label: '退格',
            heightVp: 34,
            fontSizeVp: 12,
            bgHex: this.scheme.glassRail,
            fgHex: this.scheme.textHi,
            borderHex: this.scheme.glassBorderSubtle,
            onPress: (): void => { this.tapBackspace(); }
          })
        }
        .layoutWeight(1)

        Row() {
          KeyCapButton({
            label: '空格',
            heightVp: 34,
            fontSizeVp: 12,
            bgHex: this.scheme.glassBg,
            fgHex: this.scheme.textHi,
            borderHex: this.scheme.glassBorderSubtle,
            onPress: (): void => { this.tapKey(' '); }
          })
        }
        .layoutWeight(3)

        Row() {
          KeyCapButton({
            label: '回车',
            heightVp: 34,
            fontSizeVp: 12,
            bgHex: this.scheme.accent,
            fgHex: this.scheme.onAccent,
            borderHex: this.scheme.accent,
            onPress: (): void => { this.tapEnter(); }
          })
        }
        .layoutWeight(1.5)
      }
      .width('100%')
      .padding({ left: 6, right: 6, bottom: 8 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.scheme.paperBase)
  }
}
