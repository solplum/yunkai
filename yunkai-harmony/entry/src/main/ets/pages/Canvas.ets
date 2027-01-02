import { router } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import { buffer } from '@kit.ArkTS';
import { HtmlGuard } from '../service/HtmlGuard';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { ThemeTokens } from '../theme/ThemeTokens';
import { WallpaperLayer } from '../common/WallpaperLayer';

const CANVAS_HTML_KEY: string = 'canvasHtml';

@Entry
@Component
struct CanvasPage {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @State src: string = 'about:blank';
  @State invalid: boolean = false;
  private webCtrl: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    const raw: string | undefined = AppStorage.get<string>(CANVAS_HTML_KEY);
    const safe: string | null = raw === undefined ? null : HtmlGuard.sanitize(raw);
    if (safe === null) {
      this.invalid = true;
      return;
    }
    const b64: string = buffer.from(safe, 'utf-8').toString('base64');
    this.src = 'data:text/html;base64,' + b64;
  }

  build() {
    Stack() {
      WallpaperLayer()

      Column() {
        Row({ space: 10 }) {
          Text('‹ 返回')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.accent)
            .padding({ left: 4, right: 8, top: 4, bottom: 4 })
            .onClick(() => {
              router.back();
            })
          Text('画布')
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily(ThemeTokens.FONT_SORA)
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: this.statusBarH + 10, bottom: 10 })
        .backgroundColor(this.scheme.glassBgStrong)
        .backdropBlur(ThemeTokens.BLUR_CARD)
        .border({ width: { bottom: ThemeTokens.BORDER_W }, color: this.scheme.glassBorderSubtle })

        if (this.invalid) {
          Column({ space: 10 }) {
            Text('内容无法渲染')
              .fontSize(16)
              .fontColor(this.scheme.textLow)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Web({ src: this.src, controller: this.webCtrl })
            .darkMode(WebDarkMode.Auto)
            .javaScriptAccess(false)
            .width('100%')
            .layoutWeight(1)
            .margin({ bottom: this.navBarH })
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
