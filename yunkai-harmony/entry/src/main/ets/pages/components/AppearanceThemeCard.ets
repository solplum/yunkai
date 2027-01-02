import { SkinScheme, ARCHITECTURAL_LIGHT, THEME_ID_DEFAULT, THEME_LABEL_BASE, THEME_LABEL_DARK, THEME_LABEL_LIGHT } from '../../theme/Schemes';
import { ThemeTokens } from '../../theme/ThemeTokens';
import { ThemeSpec, deriveSkinScheme, parseCustomThemesList } from '../../theme/ThemeSpec';
import { MOTION_FULL, MOTION_REDUCED, MOTION_SYSTEM, THEME_DARK, THEME_LIGHT, THEME_SYSTEM } from '../../common/ThemeMode';
import { LeafTabOption, LeafTabs, PlanPicker, PlanPickerOption } from './ControlWidgets';

class DerivedCustomItem {
  public id: string = '';
  public label: string = '';
  public paperBase: string = '';
  public accent: string = '';
  public glassBg: string = '';
}

@Component
export struct AppearanceThemeCard {
  @StorageProp('scheme') @Watch('rebuildDerived') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @Prop themeMode: string = THEME_SYSTEM;
  @Prop activeThemeId: string = THEME_ID_DEFAULT;
  @Prop @Watch('rebuildDerived') customThemesJson: string = '[]';
  @Prop reduceMotion: string = MOTION_SYSTEM;
  @State private derivedItems: DerivedCustomItem[] = [];
  @State private cachedPlanOptions: PlanPickerOption[] = [];
  onPickThemeMode: (mode: string) => void = (_m: string): void => {};
  onPickActiveTheme: (themeId: string) => void = (_id: string): void => {};
  onDeleteCustomTheme: (themeId: string) => void = (_id: string): void => {};
  onResetTheme: () => void = (): void => {};
  onPickReduceMotion: (mode: string) => void = (_m: string): void => {};

  aboutToAppear(): void {
    this.rebuildDerived('');
  }

  private rebuildDerived(_name: string): void {
    const isDark: boolean = this.scheme.isDark;
    const customs: ThemeSpec[] = parseCustomThemesList(this.customThemesJson);
    const items: DerivedCustomItem[] = [];
    for (let i: number = 0; i < customs.length; i++) {
      const t: ThemeSpec = customs[i];
      const derived = deriveSkinScheme(t, isDark);
      const item: DerivedCustomItem = new DerivedCustomItem();
      item.id = t.id;
      item.label = t.label;
      item.paperBase = derived.scheme.paperBase;
      item.accent = derived.scheme.accent;
      item.glassBg = derived.scheme.glassBg;
      items.push(item);
    }
    this.derivedItems = items;

    const plans: PlanPickerOption[] = [];
    const baseScheme: SkinScheme = SkinScheme.architectural(isDark);
    plans.push(new PlanPickerOption(
      THEME_ID_DEFAULT,
      THEME_LABEL_BASE,
      isDark ? THEME_LABEL_DARK : THEME_LABEL_LIGHT,
      baseScheme.paperBase,
      baseScheme.accent,
      baseScheme.glassBg
    ));
    for (let i: number = 0; i < items.length && plans.length < 3; i++) {
      const d: DerivedCustomItem = items[i];
      plans.push(new PlanPickerOption(d.id, d.label, d.id, d.paperBase, d.accent, d.glassBg));
    }
    this.cachedPlanOptions = plans;
  }

  private modeTabs(): LeafTabOption[] {
    return [
      new LeafTabOption(THEME_SYSTEM, '跟随系统'),
      new LeafTabOption(THEME_LIGHT, THEME_LABEL_LIGHT),
      new LeafTabOption(THEME_DARK, THEME_LABEL_DARK)
    ];
  }

  private motionTabs(): LeafTabOption[] {
    return [
      new LeafTabOption(MOTION_SYSTEM, '跟随系统'),
      new LeafTabOption(MOTION_FULL, '完整'),
      new LeafTabOption(MOTION_REDUCED, '减弱')
    ];
  }

  build() {
    Column({ space: 12 }) {
      Text('外观与主题')
        .fontSize(16)
        .fontColor(this.scheme.textMid)
        .width('100%')

      Text('明暗模式')
        .fontSize(14)
        .fontColor(this.scheme.textHi)
        .width('100%')
      LeafTabs({
        options: this.modeTabs(),
        selected: this.themeMode,
        onSelect: (val: string): void => { this.onPickThemeMode(val); }
      })

      Row({ space: 8 }) {
        Text('主题方案')
          .fontSize(14)
          .fontColor(this.scheme.textHi)
          .layoutWeight(1)
        if (this.activeThemeId !== THEME_ID_DEFAULT) {
          Text('重置默认')
            .fontSize(12)
            .fontColor(this.scheme.accent)
            .onClick(() => { this.onResetTheme(); })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      PlanPicker({
        options: this.cachedPlanOptions,
        selected: this.activeThemeId,
        onSelect: (val: string): void => { this.onPickActiveTheme(val); }
      })

      if (this.derivedItems.length > 0) {
        Column({ space: 6 }) {
          ForEach(this.derivedItems, (t: DerivedCustomItem) => {
            Row({ space: 8 }) {
              Circle()
                .width(10)
                .height(10)
                .fill(t.accent)
              Column({ space: 1 }) {
                Text(t.label)
                  .fontSize(13)
                  .fontWeight(t.id === this.activeThemeId ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(this.scheme.textHi)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(t.id)
                  .fontSize(10.5)
                  .fontColor(this.scheme.textLow)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Button(t.id === this.activeThemeId ? '使用中' : '应用')
                .fontSize(11.5)
                .height(26)
                .padding({ left: 10, right: 10 })
                .fontColor(t.id === this.activeThemeId ? this.scheme.onAccent : this.scheme.textHi)
                .backgroundColor(t.id === this.activeThemeId ? this.scheme.accent : this.scheme.glassRail)
                .borderRadius(13)
                .onClick(() => { this.onPickActiveTheme(t.id); })

              Button('删除')
                .fontSize(11.5)
                .height(26)
                .padding({ left: 9, right: 9 })
                .fontColor(this.scheme.errorAccent)
                .backgroundColor(this.scheme.glassBgStrong)
                .borderRadius(13)
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
                .onClick(() => { this.onDeleteCustomTheme(t.id); })
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor(this.scheme.glassBgStrong)
            .border({ width: ThemeTokens.BORDER_W, color: t.id === this.activeThemeId ? this.scheme.accent : this.scheme.glassBorderSubtle })
          }, (t: DerivedCustomItem) => `${t.id}_${t.label}_${t.id === this.activeThemeId ? 1 : 0}_${this.scheme.isDark ? 1 : 0}_${t.accent}_${t.paperBase}_${t.glassBg}`)
        }
        .width('100%')
      }

      Text('在对话中输入 @theme 加你的描述（例如「@theme 莫兰迪青灰护眼」）即可生成并保存专属主题，自动满足 WCAG 对比度护栏。')
        .fontSize(11.5)
        .lineHeight(17)
        .fontColor(this.scheme.textLow)
        .width('100%')

      Text('动效偏好')
        .fontSize(14)
        .fontColor(this.scheme.textHi)
        .width('100%')
        .margin({ top: 4 })
      LeafTabs({
        options: this.motionTabs(),
        selected: this.reduceMotion,
        onSelect: (val: string): void => { this.onPickReduceMotion(val); }
      })
    }
    .alignItems(HorizontalAlign.Start)
    .padding(16)
    .borderRadius(ThemeTokens.R_CARD)
    .backgroundColor(this.scheme.glassBg)
    .backdropBlur(ThemeTokens.BLUR_CARD)
    .border({
      width: ThemeTokens.BORDER_W,
      color: {
        top: this.scheme.glassBorderTop,
        left: this.scheme.glassBorder,
        right: this.scheme.glassBorder,
        bottom: this.scheme.glassBorderSubtle
      }
    })
    .shadow({ radius: 22, color: '#1F000000', offsetY: 6 })
    .width('100%')
  }
}
