import { router } from '@kit.ArkUI';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';

@Entry
@Component
struct Index {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;

  aboutToAppear(): void {
    const p: Record<string, number> = { 'convId': -1 };
    router.replaceUrl({ url: 'pages/Chat', params: p });
  }

  build() {
    Column()
      .width('100%')
      .height('100%')
      .backgroundColor(this.scheme.paperBase)
  }
}
