import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { AgentSkill } from '../model/Types';
import { SkillRepo } from '../store/SkillRepo';
import { SkillImporter } from '../service/SkillImporter';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { showFluentToast } from '../common/ThemeMode';
import { WallpaperLayer } from '../common/WallpaperLayer';
import { FluentAccordion, StrokeChecklistBadge } from './components/ChatWidgets';
import { FluentToastHost } from './components/ControlWidgets';

@Entry
@Component
struct SkillManage {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @State skills: AgentSkill[] = [];
  @State mode: string = 'none';
  @State formName: string = '';
  @State formDesc: string = '';
  @State formContent: string = '';
  @State importText: string = '';

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.refresh();
  }

  private toast(msg: string): void {
    showFluentToast(msg);
  }

  private async refresh(): Promise<void> {
    this.skills = await SkillRepo.list(this.ctx());
  }

  private closeForms(): void {
    this.mode = 'none';
    this.formName = '';
    this.formDesc = '';
    this.formContent = '';
    this.importText = '';
  }

  private openCreate(): void {
    this.formName = '';
    this.formDesc = '';
    this.formContent = '';
    this.mode = 'create';
  }

  private openImport(): void {
    this.importText = '';
    this.mode = 'import';
  }

  private async saveNew(): Promise<void> {
    const name: string = this.formName.trim();
    if (name === '') {
      this.toast('请填写技能名');
      return;
    }
    const content: string = this.formContent.trim();
    if (content === '') {
      this.toast('技能内容为空');
      return;
    }
    const id: number = await SkillRepo.insert(this.ctx(), name, this.formDesc.trim(), content, false);
    if (id < 0) {
      this.toast('技能名已存在');
      return;
    }
    this.closeForms();
    this.toast('已保存');
    await this.refresh();
  }

  private async doImport(): Promise<void> {
    const skill: AgentSkill | null = SkillImporter.parse(this.importText);
    if (skill === null) {
      this.toast('无法识别的格式');
      return;
    }
    if (skill.content.trim() === '') {
      this.toast('技能内容为空');
      return;
    }
    const id: number = await SkillRepo.insert(this.ctx(), skill.name, skill.description, skill.content, false);
    if (id < 0) {
      this.toast('技能名已存在');
      return;
    }
    this.closeForms();
    this.toast('已导入');
    await this.refresh();
  }

  private confirmDelete(skill: AgentSkill): void {
    if (skill.builtin) { return; }
    AlertDialog.show({
      title: '删除技能',
      message: `确定删除「${skill.name}」吗？`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: {
        value: '删除',
        fontColor: this.scheme.errorAccent,
        action: () => { this.doDelete(skill.id); }
      }
    });
  }

  private async doDelete(id: number): Promise<void> {
    await SkillRepo.remove(this.ctx(), id);
    this.toast('已删除');
    await this.refresh();
  }

  private async approvePending(id: number): Promise<void> {
    await SkillRepo.updateStatus(this.ctx(), id, 'active');
    this.toast('已通过启用');
    await this.refresh();
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      WallpaperLayer()

      Column() {
        Row({ space: 12 }) {
          Button('‹')
            .width(34)
            .height(34)
            .fontSize(18)
            .fontColor(this.scheme.textHi)
            .backgroundColor(this.scheme.glassBg)
            .borderRadius(17)
            .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
            .padding(0)
            .onClick(() => { router.back(); })
          Text('技能库')
            .fontSize(24)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily(ThemeTokens.FONT_SORA)
          Blank()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: this.statusBarH + 12, bottom: 8 })

        Column() {
          if (this.skills.length === 0) {
            Column({ space: 10 }) {
              Text('还没有技能，点下方新建或粘贴导入')
                .fontSize(15)
                .fontColor(this.scheme.textMid)
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 12 }) {
              ForEach(this.skills, (skill: AgentSkill) => {
                ListItem() {
                  Column({ space: 8 }) {
                    Row({ space: 8 }) {
                      StrokeChecklistBadge({
                        completed: skill.status === 'active',
                        active: skill.status === 'pending'
                      })
                      Text(skill.name)
                        .fontSize(16)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(this.scheme.textHi)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      if (skill.builtin) {
                        Text('内置')
                          .fontSize(11)
                          .fontColor(this.scheme.textHi)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .backgroundColor(this.scheme.glassRail)
                          .borderRadius(9)
                      }
                      if (skill.source === 'distilled') {
                        Text('蒸馏')
                          .fontSize(11)
                          .fontColor(this.scheme.textMid)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .backgroundColor(this.scheme.glassRail)
                          .borderRadius(9)
                      }
                      if (skill.status === 'pending') {
                        Text('待审核')
                          .fontSize(11)
                          .fontColor(this.scheme.warnAccent)
                          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                          .backgroundColor(this.scheme.accentSoft)
                          .borderRadius(9)
                      }
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)

                    Text(skill.description)
                      .fontSize(13)
                      .fontColor(this.scheme.textMid)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')

                    if (skill.targetBundle !== '') {
                      Text(`目标应用: ${skill.targetBundle}`)
                        .fontSize(11.5)
                        .fontColor(this.scheme.accent)
                        .width('100%')
                    }

                    if (skill.content.trim() !== '') {
                      FluentAccordion({
                        title: '查看说明书',
                        bodyText: skill.content.trim().length > 600
                          ? skill.content.trim().substring(0, 600) + '…'
                          : skill.content.trim(),
                        initiallyExpanded: skill.status === 'pending'
                      })
                    }

                    if (skill.status === 'pending') {
                      Row({ space: 8 }) {
                        Button('通过启用')
                          .fontSize(12)
                          .height(28)
                          .padding({ left: 12, right: 12 })
                          .fontColor(this.scheme.onAccent)
                          .backgroundColor(this.scheme.accent)
                          .borderRadius(14)
                          .onClick(() => { this.approvePending(skill.id); })
                        Button('丢弃')
                          .fontSize(12)
                          .height(28)
                          .padding({ left: 12, right: 12 })
                          .fontColor(this.scheme.errorAccent)
                          .backgroundColor(this.scheme.glassBgStrong)
                          .borderRadius(14)
                          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
                          .onClick(() => { this.doDelete(skill.id); })
                      }
                      .width('100%')
                      .padding({ top: 2 })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .padding(14)
                  .borderRadius(16)
                  .backgroundColor(this.scheme.glassBg)
                  .border({
                    width: ThemeTokens.BORDER_W,
                    color: {
                      top: this.scheme.glassBorderTop,
                      left: this.scheme.glassBorder,
                      right: this.scheme.glassBorder,
                      bottom: this.scheme.glassBorderSubtle
                    }
                  })
                  .shadow({ radius: 16, color: '#1F000000', offsetY: 5 })
                  .width('100%')
                  .gesture(LongPressGesture().onAction(() => { this.confirmDelete(skill); }))
                }
              }, (skill: AgentSkill) => `${skill.id}_${skill.status}`)
            }
            .width('100%')
            .height('100%')
            .scrollBar(BarState.Off)
          }
        }
        .layoutWeight(1)
        .width('100%')

        if (this.mode === 'create') {
          Column({ space: 10 }) {
            Text('新建技能').fontSize(15).fontColor(this.scheme.textMid).width('100%')
            Text('技能名').fontSize(13).fontColor(this.scheme.textHi).width('100%')
            TextInput({ text: this.formName, placeholder: '英文或中文名，@名字 引用' })
              .type(InputType.Normal)
              .width('100%')
              .backgroundColor(this.scheme.glassBgStrong)
              .fontColor(this.scheme.textHi)
              .placeholderColor(this.scheme.textLow)
              .borderRadius(12)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              .onChange((v: string) => { this.formName = v; })
            Text('简介').fontSize(13).fontColor(this.scheme.textHi).width('100%')
            TextInput({ text: this.formDesc, placeholder: '一句话说明这个技能做什么' })
              .type(InputType.Normal)
              .width('100%')
              .backgroundColor(this.scheme.glassBgStrong)
              .fontColor(this.scheme.textHi)
              .placeholderColor(this.scheme.textLow)
              .borderRadius(12)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              .onChange((v: string) => { this.formDesc = v; })
            Text('内容').fontSize(13).fontColor(this.scheme.textHi).width('100%')
            TextArea({ text: this.formContent, placeholder: '技能正文（多行）' })
              .width('100%')
              .height(110)
              .backgroundColor(this.scheme.glassBgStrong)
              .fontColor(this.scheme.textHi)
              .placeholderColor(this.scheme.textLow)
              .borderRadius(12)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              .onChange((v: string) => { this.formContent = v; })
            Row({ space: 10 }) {
              Button('取消', { type: ButtonType.Capsule })
                .layoutWeight(1)
                .height(40)
                .fontSize(15)
                .fontColor(this.scheme.textHi)
                .backgroundColor(this.scheme.glassRail)
                .onClick(() => { this.closeForms(); })
              Button('保存', { type: ButtonType.Capsule })
                .layoutWeight(1)
                .height(40)
                .fontSize(15)
                .fontColor(this.scheme.onAccent)
                .backgroundColor(this.scheme.accent)
                .onClick(() => { this.saveNew(); })
            }
            .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .borderRadius(18)
          .backgroundColor(this.scheme.glassBg)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
          .shadow({ radius: 20, color: '#2B000000', offsetY: 8 })
          .width('100%')
          .margin({ top: 12 })
        }

        if (this.mode === 'import') {
          Column({ space: 10 }) {
            Text('粘贴导入').fontSize(15).fontColor(this.scheme.textMid).width('100%')
            TextArea({ text: this.importText, placeholder: '粘贴 SKILL.md 全文（frontmatter 或 # 标题均可识别）' })
              .width('100%')
              .height(150)
              .backgroundColor(this.scheme.glassBgStrong)
              .fontColor(this.scheme.textHi)
              .placeholderColor(this.scheme.textLow)
              .borderRadius(12)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              .onChange((v: string) => { this.importText = v; })
            Row({ space: 10 }) {
              Button('取消', { type: ButtonType.Capsule })
                .layoutWeight(1)
                .height(40)
                .fontSize(15)
                .fontColor(this.scheme.textHi)
                .backgroundColor(this.scheme.glassRail)
                .onClick(() => { this.closeForms(); })
              Button('解析并导入', { type: ButtonType.Capsule })
                .layoutWeight(1)
                .height(40)
                .fontSize(15)
                .fontColor(this.scheme.onAccent)
                .backgroundColor(this.scheme.accent)
                .onClick(() => { this.doImport(); })
            }
            .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .padding(14)
          .borderRadius(18)
          .backgroundColor(this.scheme.glassBg)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
          .shadow({ radius: 20, color: '#2B000000', offsetY: 8 })
          .width('100%')
          .margin({ top: 12 })
        }

        Row({ space: 12 }) {
          Button('＋ 新建', { type: ButtonType.Capsule })
            .layoutWeight(1)
            .height(46)
            .fontSize(15.5)
            .fontColor(this.mode === 'create' ? this.scheme.textHi : this.scheme.onAccent)
            .backgroundColor(this.mode === 'create' ? this.scheme.glassRail : this.scheme.accent)
            .onClick(() => {
              if (this.mode === 'create') { this.closeForms(); } else { this.openCreate(); }
            })
          Button('粘贴导入', { type: ButtonType.Capsule })
            .layoutWeight(1)
            .height(46)
            .fontSize(15.5)
            .fontColor(this.mode === 'import' ? this.scheme.textHi : this.scheme.onAccent)
            .backgroundColor(this.mode === 'import' ? this.scheme.glassRail : this.scheme.accent)
            .onClick(() => {
              if (this.mode === 'import') { this.closeForms(); } else { this.openImport(); }
            })
        }
        .width('100%')
        .margin({ top: 12 })
      }
      .padding({ left: 18, right: 18, bottom: this.navBarH + 20 })
      .width('100%')
      .height('100%')

      FluentToastHost()
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
