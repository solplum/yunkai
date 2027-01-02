import { router, promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT } from '../theme/Schemes';
import { showFluentToast } from '../common/ThemeMode';
import { WallpaperLayer } from '../common/WallpaperLayer';
import { CopyMorphBtn } from './components/MicroWidgets';
import { FluentToastHost } from './components/ControlWidgets';
import { MemoryStore, CoreBlock, ArchivalRow } from '../memory/MemoryStore';
import { MemoryTools } from '../memory/MemoryTools';
import { AGENT_SYSTEM } from '../service/AgentLoop';

const DOMAIN = 0x0000;

@Entry
@Component
struct MemoryManage {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @StorageProp('reducedMotionActive') reducedMotionActive: boolean = false;
  @State persona: string = '';
  @State human: string = '';
  @State personaEditing: boolean = false;
  @State humanEditing: boolean = false;
  @State editBuf: string = '';
  @State archival: ArchivalRow[] = [];
  @State query: string = '';
  @State archivalCount: number = 0;
  private store: MemoryStore | null = null;

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.reload();
  }

  private async store_(): Promise<MemoryStore> {
    if (this.store === null) {
      this.store = await MemoryStore.create(this.ctx());
    }
    return this.store;
  }

  private async reload(): Promise<void> {
    const s = await this.store_();
    const personaBlk: CoreBlock | null = await s.getCoreBlock(MemoryTools.BLOCK_PERSONA);
    const humanBlk: CoreBlock | null = await s.getCoreBlock(MemoryTools.BLOCK_HUMAN);
    this.persona = personaBlk !== null ? personaBlk.content : '';
    this.human = humanBlk !== null ? humanBlk.content : '';
    hilog.info(DOMAIN, 'yunkai', 'mem reload: persona=%{public}d human=%{public}d', this.persona.length, this.human.length);
    this.archivalCount = await s.archivalCount();
    if (this.query.trim() === '') {
      this.archival = await s.allArchival();
    } else {
      const all = await s.allArchival();
      const q = this.query.toLowerCase();
      this.archival = all.filter((r: ArchivalRow): boolean =>
        r.content.toLowerCase().includes(q) || r.type.toLowerCase().includes(q));
    }
  }

  private async saveBlock(block: string): Promise<void> {
    const limit = block === MemoryTools.BLOCK_PERSONA ? MemoryTools.CORE_PERSONA_LIMIT : MemoryTools.CORE_HUMAN_LIMIT;
    if (this.editBuf.length > limit) {
      showFluentToast(`超出预算（${this.editBuf.length}/${limit}）`);
      return;
    }
    await (await this.store_()).putCoreBlock(block, this.editBuf);
    if (block === MemoryTools.BLOCK_PERSONA) {
      this.persona = this.editBuf;
      this.personaEditing = false;
    } else {
      this.human = this.editBuf;
      this.humanEditing = false;
    }
    showFluentToast('已保存');
  }

  private async resetPersona(): Promise<void> {
    await (await this.store_()).putCoreBlock(MemoryTools.BLOCK_PERSONA, AGENT_SYSTEM);
    this.persona = AGENT_SYSTEM;
    this.personaEditing = false;
    showFluentToast('persona 已重置为初始种子');
  }

  private toggleEdit(name: string): void {
    const doToggle = (): void => {
      if (name === 'human') {
        this.editBuf = this.human;
        this.humanEditing = !this.humanEditing;
        this.personaEditing = false;
      } else {
        this.editBuf = this.persona;
        this.personaEditing = !this.personaEditing;
        this.humanEditing = false;
      }
    };
    if (this.reducedMotionActive) {
      doToggle();
      return;
    }
    this.getUIContext().animateTo({ duration: ThemeTokens.MS_STD, curve: ThemeTokens.EASE }, doToggle);
  }

  private typeLabel(t: string): string {
    if (t === 'episode') { return '情节'; }
    if (t === 'preference') { return '偏好'; }
    if (t === 'identity') { return '身份'; }
    return '事实';
  }

  @Builder
  blockCard(name: string) {
    Column({ space: 8 }) {
      if (name === 'human') {
        Row({ space: 8 }) {
          Text('human · 用户档案')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .layoutWeight(1)
          Text(`${this.human.length}/${MemoryTools.CORE_HUMAN_LIMIT}`)
            .fontSize(11)
            .fontColor(this.scheme.textLow)
            .fontFeature('"tnum" 1')
          Text(this.humanEditing ? '取消' : '编辑')
            .fontSize(12)
            .fontColor(this.scheme.accent)
            .onClick((): void => { this.toggleEdit(name); })
        }
        .width('100%')
        if (this.humanEditing) {
          TextArea({ text: this.editBuf })
            .onChange((v: string) => { this.editBuf = v; })
            .fontSize(13)
            .height(120)
            .width('100%')
            .backgroundColor(this.scheme.glassBgStrong)
            .fontColor(this.scheme.textHi)
            .borderRadius(12)
            .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
            .transition(this.reducedMotionActive ? TransitionEffect.IDENTITY : TransitionEffect.OPACITY)
          Button('保存')
            .fontSize(13)
            .height(32)
            .fontColor(this.scheme.onAccent)
            .backgroundColor(this.scheme.accent)
            .borderRadius(16)
            .onClick((): void => { this.saveBlock(name); })
        } else {
          Text(this.human === '' ? '（空）' : this.human)
            .fontSize(12.5)
            .lineHeight(18)
            .fontColor(this.scheme.textMid)
            .width('100%')
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      } else {
        Row({ space: 8 }) {
          Text('persona · 自我定义')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .layoutWeight(1)
          Text(`${this.persona.length}/${MemoryTools.CORE_PERSONA_LIMIT}`)
            .fontSize(11)
            .fontColor(this.scheme.textLow)
            .fontFeature('"tnum" 1')
          Text('重置种子')
            .fontSize(12)
            .fontColor(this.scheme.accent)
            .onClick((): void => { this.resetPersona(); })
          Text(this.personaEditing ? '取消' : '编辑')
            .fontSize(12)
            .fontColor(this.scheme.accent)
            .onClick((): void => { this.toggleEdit(name); })
        }
        .width('100%')
        if (this.personaEditing) {
          TextArea({ text: this.editBuf })
            .onChange((v: string) => { this.editBuf = v; })
            .fontSize(13)
            .height(120)
            .width('100%')
            .backgroundColor(this.scheme.glassBgStrong)
            .fontColor(this.scheme.textHi)
            .borderRadius(12)
            .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
            .transition(this.reducedMotionActive ? TransitionEffect.IDENTITY : TransitionEffect.OPACITY)
          Button('保存')
            .fontSize(13)
            .height(32)
            .fontColor(this.scheme.onAccent)
            .backgroundColor(this.scheme.accent)
            .borderRadius(16)
            .onClick((): void => { this.saveBlock(name); })
        } else {
          Text(this.persona === '' ? '（空）' : this.persona)
            .fontSize(12.5)
            .lineHeight(18)
            .fontColor(this.scheme.textMid)
            .width('100%')
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .borderRadius(ThemeTokens.R_CARD)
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
    .shadow({ radius: 18, color: '#1A000000', offsetY: 5 })
    .width('100%')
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
            .onClick((): void => { router.back(); })
          Text('记忆')
            .fontSize(24)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily(ThemeTokens.FONT_SORA)
          Blank()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ top: this.statusBarH + 12, bottom: 10, left: 18, right: 18 })

        Scroll() {
          Column({ space: 14 }) {
            if (this.archivalCount > 10000) {
              Text(`归档已达 ${this.archivalCount} 条（软上限 10000，建议清理）`)
                .fontSize(12)
                .fontColor(this.scheme.warnAccent)
                .width('100%')
            }

            Text('核心记忆').fontSize(16).fontColor(this.scheme.textMid).width('100%')
            this.blockCard('human')
            this.blockCard('persona')

            Row({ space: 8 }) {
              Text('归档').fontSize(16).fontColor(this.scheme.textMid).layoutWeight(1)
              TextInput({ placeholder: '搜索归档', text: this.query })
                .onChange((v: string) => { this.query = v; this.reload(); })
                .fontSize(13)
                .height(34)
                .width(160)
                .backgroundColor(this.scheme.glassBgStrong)
                .fontColor(this.scheme.textHi)
                .placeholderColor(this.scheme.textLow)
                .borderRadius(12)
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              Text('清空')
                .fontSize(13)
                .fontColor(this.scheme.errorAccent)
                .onClick((): void => {
                  promptAction.showDialog({
                    title: '清空归档',
                    message: '将删除全部归档记忆，不可恢复。核心记忆不受影响。',
                    buttons: [{ text: '取消', color: '#888888' }, { text: '清空', color: '#DC2626' }]
                  }).then((res) => {
                    if (res.index === 1) {
                      this.store_().then((s) => s.clearArchival()).then(() => {
                        showFluentToast('已清空归档');
                        this.reload();
                      });
                    }
                  });
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.archival.length === 0) {
              Text(this.query === '' ? '暂无归档记忆' : `没有匹配「${this.query}」的归档`)
                .fontSize(13)
                .fontColor(this.scheme.textLow)
                .width('100%')
                .margin({ top: 20 })
            }

            Column({ space: 8 }) {
              ForEach(this.archival, (r: ArchivalRow) => {
                Column({ space: 6 }) {
                  Row({ space: 6 }) {
                    Text(this.typeLabel(r.type))
                      .fontSize(10.5)
                      .fontColor(this.scheme.accent)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .backgroundColor(this.scheme.accentSoft)
                      .borderRadius(6)
                    if (r.hitCount > 0) {
                      Text(`命中 ${r.hitCount}`)
                        .fontSize(10.5)
                        .fontColor(this.scheme.textLow)
                        .fontFeature('"tnum" 1')
                    }
                    Blank()
                    CopyMorphBtn({
                      content: r.content,
                      darkSurface: false,
                      onCopied: (): void => { showFluentToast('已复制记忆'); }
                    })
                    Text('删除')
                      .fontSize(11.5)
                      .fontColor(this.scheme.errorAccent)
                      .padding({ left: 6, right: 2 })
                      .onClick((): void => {
                        this.store_().then((s) => s.deleteArchival(r.id)).then(() => {
                          showFluentToast('已删除');
                          this.reload();
                        });
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Text(r.content)
                    .fontSize(12.5)
                    .lineHeight(18)
                    .fontColor(this.scheme.textMid)
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .padding(12)
                .borderRadius(ThemeTokens.R_CARD)
                .backgroundColor(this.scheme.glassBg)
                .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
                .width('100%')
              }, (r: ArchivalRow) => `arc_${r.id}`)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 18, right: 18, bottom: this.navBarH + 24 })
        }
        .align(Alignment.TopStart)
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')

      FluentToastHost()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.scheme.paperBase)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
