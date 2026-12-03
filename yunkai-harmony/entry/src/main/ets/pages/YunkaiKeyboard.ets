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

const KEY_BAR_ROWS: string[][] = [
  ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
  ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
  ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l'],
  ['z', 'x', 'c', 'v', 'b', 'n', 'm', '，', '。']
];

@Entry
@Component
struct YunkaiKeyboard {
  @StorageProp(IME_STORAGE_MODE) imeMode: string = 'BASIC';
  @StorageProp(IME_STORAGE_SYS_MODE) systemImeMode: string = 'BASIC';
  @StorageProp(IME_STORAGE_SENSITIVE) sensitiveField: boolean = false;
  @StorageProp(IME_STORAGE_ATTACHED) attached: boolean = false;
  @StorageProp(IME_STORAGE_EPOCH) editorEpoch: number = 0;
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
          .fontColor('#1C2430')
        Text(this.imeMode === 'FULL' ? 'FULL' : 'BASIC')
          .fontSize(11)
          .fontColor(this.imeMode === 'FULL' ? '#0F766E' : '#334155')
          .backgroundColor('#E2E8F0')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(8)
        if (this.sensitiveField) {
          Text('密码/验证码盾: 禁自动注入')
            .fontSize(11)
            .fontColor('#B91C1C')
            .backgroundColor('#FEE2E2')
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
        } else if (this.launchStatus !== '') {
          Text(this.launchStatus)
            .fontSize(10.5)
            .fontColor('#B45309')
        }
        Blank()
        if (this.systemImeMode === 'FULL') {
          Button('唤起云开')
            .height(26)
            .fontSize(11)
            .backgroundColor('#2563EB')
            .fontColor('#FFFFFF')
            .padding({ left: 10, right: 10 })
            .onClick(() => { this.openMainApp(); })
        }
        Button('收起')
          .height(26)
          .fontSize(11)
          .backgroundColor('#CBD5E1')
          .fontColor('#0F172A')
          .padding({ left: 8, right: 8 })
          .onClick(() => { ImeBridge.shared.hidePanel(); })
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 6 })

      ForEach(KEY_BAR_ROWS, (row: string[]) => {
        Row({ space: 4 }) {
          ForEach(row, (k: string) => {
            Button(k)
              .layoutWeight(1)
              .height(34)
              .fontSize(14)
              .fontColor('#0F172A')
              .backgroundColor('#FFFFFF')
              .borderRadius(6)
              .padding(0)
              .onClick(() => { this.tapKey(k); })
          })
        }
        .width('100%')
        .padding({ left: 6, right: 6 })
      })

      Row({ space: 6 }) {
        Button('退格')
          .layoutWeight(1)
          .height(34)
          .fontSize(12)
          .fontColor('#0F172A')
          .backgroundColor('#E2E8F0')
          .onClick(() => { this.tapBackspace(); })
        Button('空格')
          .layoutWeight(3)
          .height(34)
          .fontSize(12)
          .fontColor('#0F172A')
          .backgroundColor('#FFFFFF')
          .onClick(() => { this.tapKey(' '); })
        Button('回车')
          .layoutWeight(1.5)
          .height(34)
          .fontSize(12)
          .fontColor('#FFFFFF')
          .backgroundColor('#2563EB')
          .onClick(() => { this.tapEnter(); })
      }
      .width('100%')
      .padding({ left: 6, right: 6, bottom: 8 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F1F5F9')
  }
}
