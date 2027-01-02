import { Conv } from '../../model/Types';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../../theme/Schemes';
import { ThemeTokens, rubberBand } from '../../theme/ThemeTokens';
import { HistoryDrawer } from '../HistoryDrawer';

@Component
export struct ChatTopBar {
  @Prop title: string = '';
  @Prop statusBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;

  build() {
    Row({ space: 10 }) {
      Row().width(34).height(34)
      Text(this.title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.scheme.textHi)
        .fontFamily(ThemeTokens.FONT_SORA)
        .textAlign(TextAlign.Center)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Row().width(34).height(34)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: this.statusBarH + 12, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct ChatJumpBottomBtn {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onJump: () => void = (): void => {};

  build() {
    Column() {
      Column() {
        Text('↓')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.scheme.textHi)
      }
      .justifyContent(FlexAlign.Center)
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.scheme.glassBgStrong)
      .backdropBlur(ThemeTokens.BLUR_DOCK)
      .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
      .onClick(() => { this.onJump(); })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.End)
    .alignItems(HorizontalAlign.Center)
    .padding({ bottom: 10 })
    .hitTestBehavior(HitTestMode.None)
  }
}

@Component
export struct ChatDrawerOverlay {
  @Prop convs: Conv[] = [];
  @Prop activeConvId: number = -1;
  @Prop showHistory: boolean = false;
  @Link drawerX: number;
  @Prop screenW: number = 0;
  @Prop statusBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  onOpenHistory: () => void = (): void => {};
  onCloseDrawer: () => void = (): void => {};
  onAnimateTo: (x: number) => void = (_x: number): void => {};
  onNewConversation: () => void = (): void => {};
  onOpenSettings: () => void = (): void => {};
  onOpenConversation: (id: number) => void = (_id: number): void => {};
  onDeleteConversation: (c: Conv) => void = (_c: Conv): void => {};
  private dragBase: number = 0;

  private drawerW(): number {
    return this.screenW > 0 ? this.screenW * 0.80 : 300;
  }

  private openProg(): number {
    if (this.screenW <= 0) { return 0; }
    return Math.max(0, Math.min(1, 1 + this.drawerX / this.drawerW()));
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.showHistory || this.drawerX > -this.drawerW()) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(`rgba(0,0,0,${(0.35 * this.openProg()).toFixed(3)})`)
          .onClick(() => { this.onCloseDrawer(); })

        HistoryDrawer({
          convs: this.convs,
          activeConvId: this.activeConvId,
          onClose: (): void => { this.onCloseDrawer(); },
          onNewConversation: (): void => { this.onNewConversation(); },
          onOpenSettings: (): void => { this.onOpenSettings(); },
          onOpenConversation: (id: number): void => { this.onOpenConversation(id); },
          onDeleteConversation: (c: Conv): void => { this.onDeleteConversation(c); }
        })
        .translate({ x: this.drawerX })
        .gesture(
          PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 5 })
            .onActionStart((): void => { this.dragBase = this.drawerX; })
            .onActionUpdate((event: GestureEvent) => {
              this.drawerX = rubberBand(this.dragBase + event.offsetX, -this.drawerW(), 0, 24);
            })
            .onActionEnd((): void => {
              if (this.drawerX < -this.drawerW() * 0.25) {
                this.onCloseDrawer();
              } else {
                this.onAnimateTo(0);
              }
            })
        )
      }

      // Drawer handle MUST keep 2 empty Row children inside clickable Column for harmony_verify.py
      Column({ space: 3 }) {
        Row()
          .width(13)
          .height(1.8)
          .borderRadius(1)
          .backgroundColor(this.scheme.textHi)
          .rotate({ angle: this.openProg() * 45 })
          .translate({ y: this.openProg() * 2.4 })
        Row()
          .width(8 + this.openProg() * 5)
          .height(1.8)
          .borderRadius(1)
          .backgroundColor(this.scheme.textHi)
          .rotate({ angle: this.openProg() * -45 })
          .translate({ y: this.openProg() * -2.4 })
      }
      .alignItems(HorizontalAlign.End)
      .justifyContent(FlexAlign.Center)
      .width(34)
      .height(34)
      .backgroundColor(this.scheme.glassBg)
      .backdropBlur(ThemeTokens.BLUR_CARD)
      .borderRadius(17)
      .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
      .position({ x: 0, y: this.statusBarH + 12 })
      .translate({ x: this.screenW > 0 ? this.openProg() * (this.drawerW() + 6) : 0 })
      .onClick(() => {
        if (this.showHistory) { this.onCloseDrawer(); } else { this.onOpenHistory(); }
      })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
