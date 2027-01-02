import { ThemeTokens } from '../../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../../theme/Schemes';
import { LeafTabOption, LeafTabs } from './ControlWidgets';

export interface ModelSelectOption {
  value: string;
}

@Component
export struct ModelConfigCard {
  @Prop scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @Link apiProtocol: string;
  @Link baseUrl: string;
  @Link apiKey: string;
  @Link model: string;
  @Link visionModel: string;
  @Link lightModel: string;
  @Link longModel: string;
  @Link modelOptions: ModelSelectOption[];
  @Link modelSelected: string;
  @Link fetchingModels: boolean;
  onAutoSave: () => void = () => {};
  onFetchModels: () => void = () => {};

  private protocolTabs(): LeafTabOption[] {
    return [
      new LeafTabOption('auto', '自动'),
      new LeafTabOption('openai', 'OpenAI'),
      new LeafTabOption('anthropic', 'Anthropic'),
      new LeafTabOption('gemini', 'Gemini')
    ];
  }

  build() {
    Column({ space: 12 }) {
      Text('API 与多协议模型配置').fontSize(16).fontColor(this.scheme.textMid).width('100%')

      Text('接口协议').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      LeafTabs({
        options: this.protocolTabs(),
        selected: this.apiProtocol,
        onSelect: (val: string): void => {
          this.apiProtocol = val;
          this.onAutoSave();
        }
      })

      Text('API 地址').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.baseUrl, placeholder: 'https://open.bigmodel.cn/api/paas/v4' })
        .type(InputType.Normal)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
        .onChange((v: string) => { this.baseUrl = v; this.onAutoSave(); })

      Text('API 密钥（HUKS 加密存储）').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.apiKey, placeholder: 'sk-...' })
        .type(InputType.Password)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
        .onChange((v: string) => { this.apiKey = v; this.onAutoSave(); })

      Text('主模型（MAIN）').fontSize(14).fontColor(this.scheme.textHi).width('100%')
      Row({ space: 10 }) {
        TextInput({ text: this.model, placeholder: '如 glm-4.7 / claude-sonnet / gemini-2.5-flash' })
          .type(InputType.Normal)
          .layoutWeight(1)
          .backgroundColor(this.scheme.glassBgStrong)
          .fontColor(this.scheme.textHi)
          .placeholderColor(this.scheme.textLow)
          .borderRadius(12)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
          .onChange((v: string) => { this.model = v; this.onAutoSave(); })
        Button(this.fetchingModels ? '获取中…' : '获取模型列表')
          .fontSize(12.5)
          .height(38)
          .fontColor(this.scheme.textHi)
          .backgroundColor(this.scheme.glassBgStrong)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
          .enabled(!this.fetchingModels)
          .onClick(() => { this.onFetchModels(); })
      }
      .width('100%')

      if (this.modelOptions.length > 0) {
        Select(this.modelOptions as SelectOption[])
          .selected(this.modelSelected === '' ? -1 : 0)
          .value(this.modelSelected === '' ? '选择模型' : this.modelSelected)
          .width('100%')
          .onSelect((index: number) => {
            const picked: string = this.modelOptions[index].value;
            this.modelSelected = picked;
            this.model = picked;
            this.onAutoSave();
          })
      }

      Text('视觉模型（VISION，可选）').fontSize(13).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.visionModel, placeholder: '视觉模型，留空回退主模型' })
        .type(InputType.Normal)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
        .onChange((v: string) => { this.visionModel = v; this.onAutoSave(); })

      Text('轻量模型（LIGHT，摘要/蒸馏，可选）').fontSize(13).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.lightModel, placeholder: '轻量模型，留空回退主模型' })
        .type(InputType.Normal)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
        .onChange((v: string) => { this.lightModel = v; this.onAutoSave(); })

      Text('长文模型（LONG，智谱画布技能，可选）').fontSize(13).fontColor(this.scheme.textHi).width('100%')
      TextInput({ text: this.longModel, placeholder: 'glm-4.7' })
        .type(InputType.Normal)
        .width('100%')
        .backgroundColor(this.scheme.glassBgStrong)
        .fontColor(this.scheme.textHi)
        .placeholderColor(this.scheme.textLow)
        .borderRadius(12)
        .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
        .onChange((v: string) => { this.longModel = v; this.onAutoSave(); })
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
