import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { BG_LAYER_AMBIENT_GLOW, BG_LAYER_SUBTLE_GRADIENT, clampBgOpacity } from '../theme/ThemeSpec';

@Component
export struct WallpaperLayer {
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;

  private clampedOpacity(): number {
    return clampBgOpacity(this.scheme.bgLayerKind, this.scheme.bgLayerOpacity);
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.scheme.paperBase)

      if (this.scheme.bgLayerKind === BG_LAYER_SUBTLE_GRADIENT && this.clampedOpacity() > 0) {
        Column()
          .width('100%')
          .height('100%')
          .opacity(this.clampedOpacity())
          .linearGradient({
            angle: 165,
            colors: [
              [this.scheme.bgLayerColorA, 0.0],
              [this.scheme.bgLayerColorB, 1.0]
            ]
          })
      } else if (this.scheme.bgLayerKind === BG_LAYER_AMBIENT_GLOW && this.clampedOpacity() > 0) {
        Column()
          .width('100%')
          .height('100%')
          .opacity(this.clampedOpacity())
          .radialGradient({
            center: ['78%', '12%'],
            radius: '68%',
            colors: [
              [this.scheme.bgLayerColorA, 0.0],
              ['#00000000', 1.0]
            ]
          })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
  }
}
