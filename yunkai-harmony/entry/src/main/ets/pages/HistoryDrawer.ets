import { Conv } from '../model/Types';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { VectorGearBtn } from './components/MicroWidgets';

@Component
export struct HistoryDrawer {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  convs: Conv[] = [];
  activeConvId: number = -1;
  onClose: () => void = (): void => {};
  onNewConversation: () => void = (): void => {};
  onOpenSettings: () => void = (): void => {};
  onOpenConversation: (id: number) => void = (_id: number): void => {};
  onDeleteConversation: (c: Conv) => void = (_c: Conv): void => {};

  private timeLabel(ts: number): string {
    const d = new Date(ts);
    const now: number = Date.now();
    const diffMin: number = Math.floor((now - ts) / 60000);
    if (diffMin < 1) { return '刚刚'; }
    if (diffMin < 60) { return `${diffMin}分钟前`; }
    if (diffMin < 60 * 24) { return `${Math.floor(diffMin / 60)}小时前`; }
    return `${d.getMonth() + 1}-${d.getDate()}`;
  }

  build() {
    Column() {
      Column() {
        Stack({ alignContent: Alignment.TopStart }) {
          Row({ space: 10 }) {
            Text('会话')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.scheme.textHi)
              .fontFamily(ThemeTokens.FONT_SORA)
              .layoutWeight(1)
            VectorGearBtn({
              onTap: (): void => { this.onOpenSettings(); }
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .hitTestBehavior(HitTestMode.Transparent)
          .padding({ left: 20, right: 20, top: this.statusBarH + 16, bottom: 16 })
        }
        .width('100%')

        Row({ space: 10 }) {
          Button('＋ 新对话')
            .fontSize(14)
            .height(36)
            .fontColor(this.scheme.onAccent)
            .backgroundColor(this.scheme.accent)
            .borderRadius(999)
            .layoutWeight(1)
            .onClick(() => { this.onNewConversation(); })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 12 })

        if (this.convs.length === 0) {
          Text('暂无会话')
            .fontSize(14)
            .fontColor(this.scheme.textLow)
            .padding(16)
        } else {
          List({ space: 8 }) {
            ForEach(this.convs, (c: Conv) => {
              ListItem() {
                Row({ space: 10 }) {
                  Column()
                    .width(2.5)
                    .height(c.id === this.activeConvId ? 28 : 0)
                    .borderRadius(2)
                    .backgroundColor(this.scheme.accent)
                  Column({ space: 4 }) {
                    Text(c.title)
                      .fontSize(14.5)
                      .fontWeight(c.id === this.activeConvId ? FontWeight.Medium : FontWeight.Normal)
                      .fontColor(this.scheme.textHi)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                    Text(this.timeLabel(c.updatedAt))
                      .fontSize(11.5)
                      .fontColor(this.scheme.textLow)
                      .fontFeature('"tnum" 1')
                      .width('100%')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .alignItems(VerticalAlign.Center)
                .padding({ left: c.id === this.activeConvId ? 8 : 12, right: 12, top: 11, bottom: 11 })
                .borderRadius(14)
                .backgroundColor(c.id === this.activeConvId ? this.scheme.accentSoft : this.scheme.glassBg)
                .border({
                  width: ThemeTokens.BORDER_W,
                  color: c.id === this.activeConvId ? this.scheme.glassBorderTop : this.scheme.glassBorderSubtle
                })
                .width('100%')
                .onClick(() => { this.onOpenConversation(c.id); })
                .gesture(
                  LongPressGesture()
                    .onAction(() => { this.onDeleteConversation(c); })
                )
              }
            }, (c: Conv) => `${c.id}_${c.updatedAt}_${c.id === this.activeConvId ? 1 : 0}`)
          }
          .layoutWeight(1)
          .width('100%')
          .padding({ left: 12, right: 12 })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.scheme.glassBgStrong)
      .alignItems(HorizontalAlign.Start)
    }
    .width('80%')
    .height('100%')
    .backgroundColor(this.scheme.glassBgStrong)
    .backdropBlur(ThemeTokens.BLUR_DOCK)
    .border({ width: { right: ThemeTokens.BORDER_W }, color: this.scheme.glassBorder })
    .shadow({ radius: 18, color: '#1A000000', offsetX: 4, offsetY: 0 })
    .alignItems(HorizontalAlign.Start)
  }
}
