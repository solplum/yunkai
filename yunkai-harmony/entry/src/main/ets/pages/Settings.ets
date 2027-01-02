import { router } from '@kit.ArkUI';
import { bundleManager, common } from '@kit.AbilityKit';
import { AppConfig } from '../model/Types';
import { ConfigStore } from '../store/ConfigStore';
import { TaskOperationRepo } from '../store/TaskOperationRepo';
import { LlmClient } from '../service/LlmClient';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, ARCHITECTURAL_LIGHT, THEME_ID_DEFAULT } from '../theme/Schemes';
import { parseCustomThemesList, removeCustomTheme } from '../theme/ThemeSpec';
import { WallpaperLayer } from '../common/WallpaperLayer';
import {
  MOTION_SYSTEM,
  THEME_SYSTEM,
  applyReducedMotion,
  applySkinAndTheme,
  showFluentToast
} from '../common/ThemeMode';
import { ModelConfigCard, ModelSelectOption } from './components/ModelConfigCard';
import { ScreenAndImeCard } from './components/ScreenAndImeCard';
import { AppearanceThemeCard } from './components/AppearanceThemeCard';
import { FluentToastHost, LeafTabOption, LeafTabs } from './components/ControlWidgets';
import { InkSwitch } from './components/MicroWidgets';
import { ImeBridge } from '../ime/ImeBridge';
import { NativeHdcDirectTransport } from '../service/hdc/NativeHdcDirectTransport';

const APP_NAME: string = '云开';

@Extend(Column)
function glassCard(s: SkinScheme) {
  .alignItems(HorizontalAlign.Start)
  .padding(16)
  .borderRadius(ThemeTokens.R_CARD)
  .backgroundColor(s.glassBg)
  .backdropBlur(ThemeTokens.BLUR_CARD)
  .border({
    width: ThemeTokens.BORDER_W,
    color: {
      top: s.glassBorderTop,
      left: s.glassBorder,
      right: s.glassBorder,
      bottom: s.glassBorderSubtle
    }
  })
  .shadow({ radius: 22, color: '#1F000000', offsetY: 6 })
  .width('100%')
}

@Entry
@Component
struct Settings {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('navBarH') navBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = ARCHITECTURAL_LIGHT;
  @State baseUrl: string = '';
  @State apiKey: string = '';
  @State apiProtocol: string = 'auto';
  @State model: string = '';
  @State visionModel: string = '';
  @State lightModel: string = '';
  @State longModel: string = 'glm-4.7';
  @State autoRoute: boolean = true;
  @State searchProvider: string = 'bing';
  @State searchApiKey: string = '';
  @State modelOptions: ModelSelectOption[] = [];
  @State modelSelected: string = '';
  @State fetchingModels: boolean = false;
  @State themeMode: string = THEME_SYSTEM;
  @State activeThemeId: string = THEME_ID_DEFAULT;
  @State customThemesJson: string = '[]';
  @State reduceMotion: string = MOTION_SYSTEM;
  @State memoryGear: string = 'free';
  @State maxSteps: number = 50;
  @State imeSecurityMode: string = 'FULL';
  @State hdcDirectEndpoint: string = '';
  @State directProbeStatus: string = '';
  @State directProbing: boolean = false;
  @State relayUrl: string = '';
  @State relayToken: string = '';
  @State screenBlacklistRaw: string = '';
  @State unknownLockCount: number = 0;
  @State versionName: string = '';
  private saveTimer: number = -1;
  private configLoaded: boolean = false;
  private imeSelectionSeq: number = 0;
  private apiKeyDecryptFailed: boolean = false;
  private searchKeyDecryptFailed: boolean = false;
  private relayTokenDecryptFailed: boolean = false;

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  private gearTabs(): LeafTabOption[] {
    return [
      new LeafTabOption('strict', '严格'),
      new LeafTabOption('standard', '标准'),
      new LeafTabOption('free', '自由')
    ];
  }

  private stepTabs(): LeafTabOption[] {
    return [
      new LeafTabOption('10', '省流 10'),
      new LeafTabOption('25', '标准 25'),
      new LeafTabOption('50', '深度 50'),
      new LeafTabOption('100', '探索 100')
    ];
  }

  private searchTabs(): LeafTabOption[] {
    return [
      new LeafTabOption('bing', '必应(免key)'),
      new LeafTabOption('deepseek', 'DeepSeek')
    ];
  }

  aboutToAppear(): void {
    this.loadConfig();
    this.versionName = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;

    this.themeMode = ConfigStore.getThemeModeSync(this.ctx());
    this.activeThemeId = ConfigStore.getActiveThemeIdSync(this.ctx());
    this.customThemesJson = ConfigStore.getCustomThemesJsonSync(this.ctx());
    this.reduceMotion = ConfigStore.getReduceMotionSync(this.ctx());
    ConfigStore.getMemoryGear(this.ctx())
      .then((g: string) => { this.memoryGear = g; });
    ConfigStore.getMaxSteps(this.ctx())
      .then((n: number) => { this.maxSteps = n; });
    const initImeSeq = this.imeSelectionSeq;
    ConfigStore.getImeSecurityMode(this.ctx())
      .then((m: string) => {
        if (this.imeSelectionSeq === initImeSeq) {
          this.imeSecurityMode = m;
          ImeBridge.shared.setSecurityMode(m);
        }
      });
  }

  aboutToDisappear(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
      this.autoSaveNow();
    }
  }

  private pickThemeMode(mode: string): void {
    this.themeMode = mode;
    ConfigStore.setThemeMode(this.ctx(), mode).then(() => {
      applySkinAndTheme(this.ctx(), mode, this.activeThemeId, this.customThemesJson);
    });
  }

  private pickActiveTheme(themeId: string): void {
    this.activeThemeId = themeId;
    ConfigStore.setActiveThemeId(this.ctx(), themeId).then(() => {
      applySkinAndTheme(this.ctx(), this.themeMode, themeId, this.customThemesJson);
      this.toast(themeId === THEME_ID_DEFAULT ? '已切回极简基座' : '主题已应用');
    });
  }

  private deleteCustomTheme(themeId: string): void {
    const nextList = removeCustomTheme(parseCustomThemesList(this.customThemesJson), themeId);
    ConfigStore.setCustomThemesJson(this.ctx(), JSON.stringify(nextList)).then((savedJson: string) => {
      this.customThemesJson = savedJson;
      if (this.activeThemeId === themeId) {
        this.activeThemeId = THEME_ID_DEFAULT;
      }
      applySkinAndTheme(this.ctx(), this.themeMode, this.activeThemeId, savedJson);
      this.toast('已删除自定义主题');
    });
  }

  private resetTheme(): void {
    this.pickActiveTheme(THEME_ID_DEFAULT);
  }

  private pickReduceMotion(mode: string): void {
    this.reduceMotion = mode;
    ConfigStore.setReduceMotion(this.ctx(), mode).then((clean: string) => {
      this.reduceMotion = clean;
      applyReducedMotion(clean);
      this.toast('动效偏好已更新');
    });
  }

  private pickGear(gear: string): void {
    this.memoryGear = gear;
    ConfigStore.setMemoryGear(this.ctx(), gear);
  }

  private pickSteps(steps: number): void {
    this.maxSteps = steps;
    ConfigStore.setMaxSteps(this.ctx(), steps);
  }

  private pickImeMode(mode: string): void {
    const prev = this.imeSecurityMode;
    const clean = ConfigStore.sanitizeImeMode(mode);
    const seq = ++this.imeSelectionSeq;
    this.imeSecurityMode = clean;
    ImeBridge.shared.setSecurityMode(clean);
    ConfigStore.setImeSecurityMode(this.ctx(), clean).catch((_e: Error): void => {
      if (this.imeSelectionSeq === seq) {
        this.imeSecurityMode = prev;
        ImeBridge.shared.setSecurityMode(prev);
        this.toast('输入法安全模式保存失败，已恢复原设置');
      }
    });
  }

  private async loadConfig(): Promise<void> {
    const loadImeSeq = this.imeSelectionSeq;
    const cfg: AppConfig = await ConfigStore.load(this.ctx());
    this.baseUrl = cfg.baseUrl;
    this.apiKey = cfg.apiKey;
    this.apiProtocol = cfg.apiProtocol;
    this.model = cfg.model;
    this.visionModel = cfg.visionModel;
    this.lightModel = cfg.lightModel;
    this.longModel = cfg.longModel;
    this.autoRoute = cfg.autoRoute;
    this.searchProvider = cfg.searchProvider;
    this.searchApiKey = cfg.searchApiKey;
    this.memoryGear = cfg.memoryGear;
    this.maxSteps = cfg.maxSteps;
    this.hdcDirectEndpoint = cfg.hdcDirectEndpoint;
    this.relayUrl = cfg.relayUrl;
    this.relayToken = cfg.relayToken;
    this.screenBlacklistRaw = cfg.screenBlacklistRaw;
    if (this.imeSelectionSeq === loadImeSeq) {
      this.imeSecurityMode = cfg.imeSecurityMode;
      ImeBridge.shared.setSecurityMode(cfg.imeSecurityMode);
    }
    this.apiKeyDecryptFailed = cfg.apiKeyDecryptFailed;
    this.searchKeyDecryptFailed = cfg.searchKeyDecryptFailed;
    this.relayTokenDecryptFailed = cfg.relayTokenDecryptFailed;
    try {
      const unknownOps = await TaskOperationRepo.listUnknown(this.ctx());
      this.unknownLockCount = unknownOps.length;
    } catch (_e) {
      this.unknownLockCount = 0;
    }
    this.configLoaded = true;
    if (this.apiKeyDecryptFailed || this.searchKeyDecryptFailed || this.relayTokenDecryptFailed) {
      this.toast('密钥解密失败，已保留原密文；如需更换请重新输入密钥');
    }
  }

  private async resolveUnknownLocks(): Promise<void> {
    const cleared = await TaskOperationRepo.resolveAllUnknown(this.ctx());
    this.unknownLockCount = 0;
    this.toast(`已核销解锁 ${cleared} 条挂起写状态`);
  }

  private async probeDirectHdc(): Promise<void> {
    if (this.directProbing) { return; }
    const parsed = NativeHdcDirectTransport.parseEndpoint(this.hdcDirectEndpoint);
    if (parsed === null) {
      this.directProbeStatus = '端点无效，仅支持本机端口（1-65535）或 127.0.0.1:端口';
      return;
    }
    this.directProbing = true;
    this.directProbeStatus = '正在连接无线调试（首次请在系统弹窗点始终信任）…';
    const transport = new NativeHdcDirectTransport(parsed.host, parsed.port, 15000, this.ctx(), 25000, false);
    try {
      const resp = await transport.execAction({ action: 'probe', displayId: 0 });
      if (resp.ok) {
        this.directProbeStatus = `直连就绪 (${resp.detail})`;
      } else if (resp.detail.includes('hdc_auth_pending')) {
        this.directProbeStatus = '等待系统授权：请在弹窗点击「始终信任」后再次点击「测试直连」';
      } else {
        this.directProbeStatus = `直连失败: ${resp.detail}`;
      }
    } catch (e) {
      this.directProbeStatus = `直连异常: ${(e as Error).message}`;
    } finally {
      await transport.close();
      this.directProbing = false;
    }
  }

  private collect(): AppConfig {
    const c = new AppConfig();
    c.baseUrl = this.baseUrl.trim();
    c.apiKey = this.apiKey.trim();
    c.apiProtocol = this.apiProtocol;
    c.model = this.model.trim();
    c.visionModel = this.visionModel.trim();
    c.lightModel = this.lightModel.trim();
    c.longModel = this.longModel.trim();
    c.autoRoute = this.autoRoute;
    c.searchProvider = this.searchProvider;
    c.searchApiKey = this.searchApiKey.trim();
    c.imeSecurityMode = this.imeSecurityMode;
    c.hdcDirectEndpoint = this.hdcDirectEndpoint.trim();
    c.relayUrl = this.relayUrl.trim();
    c.relayToken = this.relayToken.trim();
    c.screenBlacklistRaw = this.screenBlacklistRaw.trim();
    return c;
  }

  private toast(msg: string): void {
    showFluentToast(msg);
  }

  private autoSave(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.autoSaveNow();
    }, 500);
  }

  private async autoSaveNow(): Promise<void> {
    if (!this.configLoaded) { return; }
    const cfg: AppConfig = await ConfigStore.load(this.ctx());
    cfg.baseUrl = this.baseUrl.trim();
    cfg.apiKey = this.apiKey.trim();
    cfg.apiKeyDecryptFailed = this.apiKeyDecryptFailed && cfg.apiKey === '';
    cfg.apiProtocol = this.apiProtocol;
    cfg.model = this.model.trim();
    cfg.visionModel = this.visionModel.trim();
    cfg.lightModel = this.lightModel.trim();
    cfg.longModel = this.longModel.trim();
    cfg.autoRoute = this.autoRoute;
    cfg.searchProvider = this.searchProvider;
    cfg.searchApiKey = this.searchApiKey.trim();
    cfg.searchKeyDecryptFailed = this.searchKeyDecryptFailed && cfg.searchApiKey === '';
    cfg.hdcDirectEndpoint = this.hdcDirectEndpoint.trim();
    cfg.relayUrl = this.relayUrl.trim();
    cfg.relayToken = this.relayToken.trim();
    cfg.relayTokenDecryptFailed = this.relayTokenDecryptFailed && cfg.relayToken === '';
    cfg.screenBlacklistRaw = this.screenBlacklistRaw.trim();
    await ConfigStore.save(this.ctx(), cfg);
  }

  private async fetchModels(): Promise<void> {
    const cfg: AppConfig = this.collect();
    if (cfg.baseUrl === '' || cfg.apiKey === '') {
      this.toast('请先填写 API 地址和密钥');
      return;
    }
    this.fetchingModels = true;
    try {
      const llm = new LlmClient(cfg);
      const ids: string[] = await llm.listModels();
      if (ids.length === 0) {
        this.toast('模型列表为空');
        return;
      }
      const opts: ModelSelectOption[] = [];
      for (let i = 0; i < ids.length; i++) {
        opts.push({ value: ids[i] } as ModelSelectOption);
      }
      this.modelOptions = opts;
      this.toast(`获取到 ${ids.length} 个模型，请在下拉中选择`);
    } catch (e) {
      this.toast('获取失败：' + (e as Error).message);
    } finally {
      this.fetchingModels = false;
    }
  }

  private async save(): Promise<void> {
    const cfg: AppConfig = this.collect();
    if (cfg.baseUrl === '' || cfg.apiKey === '' || cfg.model === '') {
      this.toast('API 地址、密钥、模型名都不能为空');
      return;
    }
    await this.autoSaveNow();
    this.toast('已保存');
    router.back();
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
          Text('设置')
            .fontSize(24)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily(ThemeTokens.FONT_SORA)
          Blank()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 18, right: 18, top: this.statusBarH + 10, bottom: 10 })
        .backgroundColor(this.scheme.glassBgStrong)
        .backdropBlur(ThemeTokens.BLUR_CARD)
        .border({ width: { bottom: ThemeTokens.BORDER_W }, color: this.scheme.glassBorderSubtle })

        Scroll() {
          Column({ space: 16 }) {
            // Appearance & Custom Theme Card
          AppearanceThemeCard({
            themeMode: this.themeMode,
            activeThemeId: this.activeThemeId,
            customThemesJson: this.customThemesJson,
            reduceMotion: this.reduceMotion,
            onPickThemeMode: (mode: string): void => { this.pickThemeMode(mode); },
            onPickActiveTheme: (id: string): void => { this.pickActiveTheme(id); },
            onDeleteCustomTheme: (id: string): void => { this.deleteCustomTheme(id); },
            onResetTheme: (): void => { this.resetTheme(); },
            onPickReduceMotion: (mode: string): void => { this.pickReduceMotion(mode); }
          })

          // Yishu Memory & Step Budget Card (stacked vertically to prevent Pura 70 right-edge clipping)
          Column({ space: 10 }) {
            Text('忆枢记忆').fontSize(16).fontColor(this.scheme.textMid).width('100%')

            Text('记忆隐私').fontSize(14).fontColor(this.scheme.textHi).width('100%')
            LeafTabs({
              options: this.gearTabs(),
              selected: this.memoryGear,
              onSelect: (val: string): void => { this.pickGear(val); }
            })
            Text('严格：拒证件与密码 · 标准：拒证件 · 自由：不拦截')
              .fontSize(11)
              .fontColor(this.scheme.textLow)
              .width('100%')

            Text('任务步数').fontSize(14).fontColor(this.scheme.textHi).width('100%').margin({ top: 4 })
            LeafTabs({
              options: this.stepTabs(),
              selected: String(this.maxSteps),
              onSelect: (val: string): void => { this.pickSteps(Number(val)); }
            })

            Row({ space: 8 }) {
              Text('记忆管理').fontSize(15).fontColor(this.scheme.textHi)
              Blank()
              Text('›')
                .fontSize(18)
                .fontColor(this.scheme.accent)
                .padding({ left: 16, right: 4 })
            }
            .width('100%')
            .padding({ top: 6 })
            .onClick((): void => { router.pushUrl({ url: 'pages/MemoryManage' }); })
          }
          .glassCard(this.scheme)

          // API & Multi-Protocol Model Card
          ModelConfigCard({
            scheme: this.scheme,
            apiProtocol: $apiProtocol,
            baseUrl: $baseUrl,
            apiKey: $apiKey,
            model: $model,
            visionModel: $visionModel,
            lightModel: $lightModel,
            longModel: $longModel,
            modelOptions: $modelOptions,
            modelSelected: $modelSelected,
            fetchingModels: $fetchingModels,
            onAutoSave: () => { this.autoSave(); },
            onFetchModels: () => { this.fetchModels(); }
          })

          // Web Search Card
          Column({ space: 12 }) {
            Text('联网搜索').fontSize(16).fontColor(this.scheme.textMid).width('100%')
            Text('搜索源').fontSize(14).fontColor(this.scheme.textHi).width('100%')
            LeafTabs({
              options: this.searchTabs(),
              selected: this.searchProvider,
              onSelect: (val: string): void => {
                this.searchProvider = val;
                this.autoSave();
              }
            })
            Text('搜索密钥').fontSize(14).fontColor(this.scheme.textHi).width('100%')
            TextInput({ text: this.searchApiKey, placeholder: 'DeepSeek 搜索 key（可选）' })
              .type(InputType.Password)
              .width('100%')
              .backgroundColor(this.scheme.glassBgStrong)
              .fontColor(this.scheme.textHi)
              .placeholderColor(this.scheme.textLow)
              .borderRadius(12)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorderSubtle })
              .onChange((v: string) => { this.searchApiKey = v; this.autoSave(); })
            Text('必应免密钥；DeepSeek 搜索若留空且大模型为官方直连，将自动复用大模型密钥。')
              .fontSize(11.5).lineHeight(17).fontColor(this.scheme.textLow).width('100%')
          }
          .glassCard(this.scheme)

          // Skill Auto-Route Card with InkSwitch
          Column({ space: 8 }) {
            Row({ space: 10 }) {
              Text('技能自动路由').fontSize(15).fontColor(this.scheme.textHi).layoutWeight(1)
              InkSwitch({
                checked: this.autoRoute,
                onToggle: (next: boolean): void => {
                  this.autoRoute = next;
                  this.autoSave();
                }
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            Text('关=仅 @名字 手动触发技能')
              .fontSize(11.5).fontColor(this.scheme.textLow).width('100%')
          }
          .glassCard(this.scheme)

          ScreenAndImeCard({
            scheme: this.scheme,
            imeSecurityMode: $imeSecurityMode,
            hdcDirectEndpoint: $hdcDirectEndpoint,
            directProbeStatus: this.directProbeStatus,
            directProbing: this.directProbing,
            relayUrl: $relayUrl,
            relayToken: $relayToken,
            screenBlacklistRaw: $screenBlacklistRaw,
            unknownLockCount: this.unknownLockCount,
            onSelectMode: (m: string) => { this.pickImeMode(m); },
            onProbeDirect: () => { this.probeDirectHdc(); },
            onAutoSave: () => { this.autoSave(); },
            onResolveUnknownLocks: () => { this.resolveUnknownLocks(); }
          })

          Row() {
            Text('技能库').fontSize(15).fontColor(this.scheme.textHi)
            Blank()
            Text('›').fontSize(20).fontColor(this.scheme.accent)
          }
          .padding({ left: 16, right: 16, top: 14, bottom: 14 })
          .borderRadius(ThemeTokens.R_CARD)
          .backgroundColor(this.scheme.glassBg)
          .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
          .shadow({ radius: 22, color: '#1F000000', offsetY: 6 })
          .width('100%')
          .onClick(() => { router.pushUrl({ url: 'pages/SkillManage' }); })

          Button('保存', { type: ButtonType.Capsule })
            .width('100%')
            .height(46)
            .fontSize(16.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.onAccent)
            .backgroundColor(this.scheme.accent)
            .onClick(() => { this.save(); })

          Column({ space: 6 }) {
            Text(APP_NAME)
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.scheme.textHi)
              .fontFamily(ThemeTokens.FONT_SORA)
            Text('一个安静的 AI 对话空间')
              .fontSize(12)
              .fontColor(this.scheme.textMid)
            Text(`版本 ${this.versionName}`)
              .fontSize(10.5)
              .fontColor(this.scheme.textLow)
              .fontFeature('"tnum" 1')
          }
          .alignItems(HorizontalAlign.Center)
          .padding(16)
          .width('100%')
        }
        .padding({ left: 18, right: 18, top: 14, bottom: this.navBarH + 36 })
        .width('100%')
      }
      .align(Alignment.TopStart)
      .scrollable(ScrollDirection.Vertical)
      .layoutWeight(1)
      .width('100%')
      }
      .width('100%')
      .height('100%')

      FluentToastHost()
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
