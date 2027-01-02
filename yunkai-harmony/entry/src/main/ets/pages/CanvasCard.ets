import { webview } from '@kit.ArkWeb';
import { buffer } from '@kit.ArkTS';
import { HtmlGuard } from '../service/HtmlGuard';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { ThemeTokens } from '../theme/ThemeTokens';
import { VectorExpandIcon } from './components/MicroWidgets';

@Component
export struct CanvasCard {
  html: string = '';
  onOpen: () => void = (): void => {};
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  private dataSrc: string = 'about:blank';
  private invalid: boolean = false;
  private webCtrl: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    const safe: string | null = HtmlGuard.sanitize(this.html);
    if (safe === null) {
      this.invalid = true;
      return;
    }
    const b64: string = buffer.from(safe, 'utf-8').toString('base64');
    this.dataSrc = 'data:text/html;base64,' + b64;
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        Text('画布 · 点此全屏查看')
          .fontSize(12)
          .fontColor(this.scheme.textMid)
          .fontFamily(ThemeTokens.FONT_SORA)
          .layoutWeight(1)
        VectorExpandIcon({ colorHex: this.scheme.accent, iconSize: 14 })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor(this.scheme.glassBgStrong)
      .border({ width: { bottom: ThemeTokens.BORDER_W }, color: this.scheme.glassBorderSubtle })
      .onClick(() => { this.onOpen(); })

      if (this.invalid) {
        Column() {
          Text('内容无法渲染')
            .fontSize(14)
            .fontColor(this.scheme.textLow)
        }
        .width('100%')
        .height(420)
        .justifyContent(FlexAlign.Center)
      } else {
        Web({ src: this.dataSrc, controller: this.webCtrl })
          .darkMode(WebDarkMode.Auto)
          .javaScriptAccess(false)
          .width('100%')
          .height(420)
      }
    }
    .width('100%')
    .borderRadius(16)
    .clip(true)
    .border({
      width: ThemeTokens.BORDER_W,
      color: {
        top: this.scheme.glassBorderTop,
        left: this.scheme.glassBorder,
        right: this.scheme.glassBorder,
        bottom: this.scheme.glassBorderSubtle
      }
    })
    .backgroundColor(this.scheme.glassBg)
  }
}
