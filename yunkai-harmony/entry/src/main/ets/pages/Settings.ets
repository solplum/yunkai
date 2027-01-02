// 设置页：外观（壁纸自定义）+ OpenAI 兼容三项配置 + 获取模型列表 + 技能自动路由开关 + 独立搜索配置 + 关于
// （联网方式三选已下线：agent 自主决定何时搜索，searchMode 字段保留不迁移）
import { router, promptAction } from '@kit.ArkUI';
import { bundleManager } from '@kit.AbilityKit';
import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppConfig } from '../model/Types';
import { ConfigStore } from '../store/ConfigStore';
import { TaskOperationRepo } from '../store/TaskOperationRepo';
import { LlmClient } from '../service/LlmClient';
import { ThemeTokens } from '../theme/ThemeTokens';
import { SkinScheme, CLEAR_LIGHT } from '../theme/Schemes';
import { WallpaperLayer } from '../common/WallpaperLayer';
import { applySkinAndTheme, THEME_DARK, THEME_LIGHT, THEME_SYSTEM } from '../common/ThemeMode';
import { SKIN_AURORA, SKIN_CLEAR } from '../theme/Schemes';
import { ModelConfigCard, ModelSelectOption } from './components/ModelConfigCard';
import { ScreenAndImeCard } from './components/ScreenAndImeCard';
import { ImeBridge } from '../ime/ImeBridge';
import { NativeHdcDirectTransport } from '../service/hdc/NativeHdcDirectTransport';

const APP_NAME: string = '云开';

// 玻璃卡片统一外壳（@Extend 无 this，皮肤 token 经参数传入）
@Extend(Column)
function glassCard(s: SkinScheme) {
  .alignItems(HorizontalAlign.Start)
  .padding(16)
  .borderRadius(ThemeTokens.R_CARD)
  .backgroundColor(s.glassBg)
  .backdropBlur(ThemeTokens.BLUR_CARD)
  .border({ width: ThemeTokens.BORDER_W, color: s.glassBorder })
  .shadow({ radius: 28, color: '#40000000', offsetY: 8 })
  .width('100%')
}

@Entry
@Component
struct Settings {
  @StorageProp('statusBarH') statusBarH: number = 0;
  @StorageProp('scheme') scheme: SkinScheme = CLEAR_LIGHT;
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
  @State wallpaperLabel: string = '默认';
  @State themeMode: string = THEME_SYSTEM;
  @State skinId: string = SKIN_CLEAR;
  // 忆枢 M5b：隐私挡位 + 任务步数（选中即写，独立于「保存」）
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
  // 自动保存防抖定时器（-1=无挂起）；输入停顿 500ms 后落盘，离页时兜底冲刷
  private saveTimer: number = -1;
  private configLoaded: boolean = false;
  private imeSelectionSeq: number = 0;
  private apiKeyDecryptFailed: boolean = false;
  private searchKeyDecryptFailed: boolean = false;
  private relayTokenDecryptFailed: boolean = false;

  private ctx(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.loadConfig();
    // 版本号读包信息（不再硬编码；与 app.json5 的 versionName 同源）
    this.versionName = bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;

    this.themeMode = ConfigStore.getThemeModeSync(this.ctx());
    this.skinId = ConfigStore.getSkinIdSync(this.ctx());
    ConfigStore.getWallpaper(this.ctx())
      .then((p: string) => { this.wallpaperLabel = p === '' ? '默认' : '自定义'; });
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

  // 离页兜底：尚有未落盘的输入立即写入（自动保存的产品动机就是防丢，500ms 窗口内退出也不能漏）
  aboutToDisappear(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
      this.autoSaveNow();
    }
  }

  // 主题档位/皮肤切换：持久化 + 立即生效（applySkinAndTheme 单点重算 token，同时刷 AppStorage）
  private pickTheme(mode: string): void {
    this.themeMode = mode;
    ConfigStore.setThemeMode(this.ctx(), mode).then(() => {
      AppStorage.setOrCreate('themeMode', mode);
      applySkinAndTheme(this.ctx(), mode, this.skinId);
    });
  }

  private pickSkin(skinId: string): void {
    this.skinId = skinId;
    ConfigStore.setSkinId(this.ctx(), skinId).then(() => {
      applySkinAndTheme(this.ctx(), this.themeMode, skinId);
    });
  }

  // 忆枢：隐私挡位（未知值由 PrivacyGate 回退 strict）与任务步数——选中即写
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
    if (this.directProbing) {
      return;
    }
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
    promptAction.showToast({ message: msg, duration: 2500 });
  }

  // ===== 自动保存（产品改动：真机漏点「保存」丢配置 → 字段输入即持久化）=====
  // 文本字段 onChange 触发：500ms 防抖后落盘
  private autoSave(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.autoSaveNow();
    }, 500);
  }

  // 落盘本体：以已存配置为底、当前 @State 覆盖本页可编辑六项再全量写回——
  // 勿用裸 new AppConfig()（会把 longModel/memoryGear/maxSteps/searchMode 冲回默认值）
  private async autoSaveNow(): Promise<void> {
    if (!this.configLoaded) {
      return;
    }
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
    // 与自动保存同一路径（合并落盘，保住 longModel/memoryGear/maxSteps 等非本页 @State 字段）
    await this.autoSaveNow();
    this.toast('已保存');
    router.back();
  }

  // 选图 → 复制进沙箱 → 写入 ConfigStore（返回对话页生效）
  private async pickWallpaper(): Promise<void> {
    try {
      const picker = new photoAccessHelper.PhotoViewPicker();
      const res: photoAccessHelper.PhotoSelectResult = await picker.select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
        maxSelectNumber: 1
      });
      if (res.photoUris.length === 0) { return; }
      const ctx = this.ctx();
      const dstPath: string = ctx.filesDir + '/wallpaper_custom.jpg';
      const srcFile: fs.File = fs.openSync(res.photoUris[0], fs.OpenMode.READ_ONLY);
      const dstFile: fs.File = fs.openSync(dstPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.copyFileSync(srcFile.fd, dstFile.fd);
      fs.closeSync(srcFile);
      fs.closeSync(dstFile);
      await ConfigStore.setWallpaper(ctx, 'file://' + dstPath);
      // 门0 审查：经 AppStorage 推送即时生效（WallpaperLayer @StorageProp 订阅），
      // 不再依赖「返回对话页」的页面重建（pushUrl 返回不重建，原文案兑现不了）
      AppStorage.setOrCreate('wallpaperUri', 'file://' + dstPath);
      this.wallpaperLabel = '自定义';
      this.toast('壁纸已更换');
    } catch (e) {
      this.toast('更换失败：' + (e as Error).message);
    }
  }

  private async resetWallpaper(): Promise<void> {
    await ConfigStore.setWallpaper(this.ctx(), '');
    AppStorage.setOrCreate('wallpaperUri', '');
    this.wallpaperLabel = '默认';
    this.toast('已恢复默认壁纸');
  }

  build() {
    Stack() {
      WallpaperLayer()

      Scroll() {
      Column({ space: 18 }) {
        // ===== 顶栏：返回玻璃圆钮 + 标题 =====
        Row({ space: 12 }) {
          Button('‹')
            .width(34)
            .height(34)
            .fontSize(18)
            .fontColor(this.scheme.textHi)
            .backgroundColor(this.scheme.glassBg)
            .backdropBlur(20)
            .borderRadius(17)
            .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
            .padding(0)
            .onClick(() => {
              router.back();
            })
          Text('设置')
            .fontSize(26)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily('Sora, HarmonyOS Sans')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: this.statusBarH + 12 })

        // ===== 外观卡片：壁纸自定义（点更换 / 长按恢复默认） =====
        Column({ space: 10 }) {
          Text('忆枢记忆').fontSize(16).fontColor(this.scheme.textMid).width('100%')
          // 忆枢 M5b：记忆隐私三挡（协议 §5，选中即写）+ 记忆管理入口 + 任务步数三档（§2）
          Text('记忆隐私').fontSize(15).fontColor(this.scheme.textHi)
          Row({ space: 8 }) {
            Button('严格')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.memoryGear === 'strict' ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.memoryGear === 'strict' ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.memoryGear === 'strict' ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickGear('strict'); })
            Button('标准')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.memoryGear === 'standard' ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.memoryGear === 'standard' ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.memoryGear === 'standard' ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickGear('standard'); })
            Button('自由')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.memoryGear === 'free' ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.memoryGear === 'free' ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.memoryGear === 'free' ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickGear('free'); })
            Blank()
            Text('拒证件·拒密码 / 拒证件 / 不拦').fontSize(10).fontColor(this.scheme.textLow)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          Row({ space: 8 }) {
            Text('任务步数').fontSize(15).fontColor(this.scheme.textHi)
            Button('省流 10')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.maxSteps === 10 ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.maxSteps === 10 ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.maxSteps === 10 ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickSteps(10); })
            Button('标准 25')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.maxSteps === 25 ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.maxSteps === 25 ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.maxSteps === 25 ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickSteps(25); })
            Button('深度 50')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.maxSteps === 50 ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.maxSteps === 50 ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.maxSteps === 50 ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickSteps(50); })
            Button('探索 100')
              .fontSize(12).height(30).padding({ left: 12, right: 12 })
              .fontColor(this.maxSteps === 100 ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.maxSteps === 100 ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.maxSteps === 100 ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickSteps(100); })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          Row({ space: 8 }) {
            Text('记忆管理').fontSize(15).fontColor(this.scheme.textHi)
            Blank()
            Text('›')
              .fontSize(18)
              .fontColor(this.scheme.textHi)
              .padding({ left: 16, right: 4 })
          }
          .width('100%')
          .onClick((): void => { router.pushUrl({ url: 'pages/MemoryManage' }); })
          Text('外观').fontSize(16).fontColor(this.scheme.textMid).width('100%')
          // 设计（皮肤）：通透=现役玻璃壁纸；极光=流动辉光替代壁纸。写入即生效
          Row({ space: 8 }) {
            Text('设计').fontSize(15).fontColor(this.scheme.textHi)
            Blank()
            Button('通透')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .fontColor(this.skinId === SKIN_CLEAR ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.skinId === SKIN_CLEAR ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.skinId === SKIN_CLEAR ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickSkin(SKIN_CLEAR); })
            Button('极光')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .fontColor(this.skinId === SKIN_AURORA ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.skinId === SKIN_AURORA ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.skinId === SKIN_AURORA ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickSkin(SKIN_AURORA); })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          // 主题档位：写入即生效（手动档调 setColorMode，跟随系统档吃系统明暗）
          Row({ space: 8 }) {
            Text('主题').fontSize(15).fontColor(this.scheme.textHi)
            Blank()
            Button('跟随系统')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .fontColor(this.themeMode === THEME_SYSTEM ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.themeMode === THEME_SYSTEM ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.themeMode === THEME_SYSTEM ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickTheme(THEME_SYSTEM); })
            Button('浅色')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .fontColor(this.themeMode === THEME_LIGHT ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.themeMode === THEME_LIGHT ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.themeMode === THEME_LIGHT ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickTheme(THEME_LIGHT); })
            Button('深色')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .fontColor(this.themeMode === THEME_DARK ? this.scheme.accent : this.scheme.textHi)
              .backgroundColor(this.themeMode === THEME_DARK ? this.scheme.glassBgStrong : this.scheme.glassBg)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.themeMode === THEME_DARK ? this.scheme.accent : this.scheme.glassBorder })
              .onClick(() => { this.pickTheme(THEME_DARK); })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          Row({ space: 10 }) {
            Text('壁纸').fontSize(15).fontColor(this.scheme.textHi)
            Text(this.wallpaperLabel).fontSize(13).fontColor(this.scheme.textLow)
            Blank()
            Button('恢复默认')
              .fontSize(13)
              .height(30)
              .fontColor(this.scheme.textMid)
              .backgroundColor(this.scheme.glassBgStrong)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
              .onClick(() => { this.resetWallpaper(); })
            Button('选择图片')
              .fontSize(13)
              .height(30)
              .fontColor(this.scheme.textHi)
              .backgroundColor(this.scheme.glassBgStrong)
              .borderRadius(15)
              .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
              .onClick(() => {
                this.pickWallpaper();
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          if (this.skinId === SKIN_AURORA) {
            Text('极光皮肤自带背景光，壁纸仅在「通透」皮肤显示')
              .fontSize(10.5).fontColor(this.scheme.textLow).width('100%')
          }
        }
        .glassCard(this.scheme)

        // ===== API 与多协议模型配置卡片 =====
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

        // ===== 联网搜索卡片（搜索源/密钥；联网方式三选已下线，agent 自主决定何时搜索） =====
        Column({ space: 12 }) {
          Text('联网搜索').fontSize(16).fontColor(this.scheme.textMid).width('100%')

          Text('搜索源').fontSize(14).fontColor(this.scheme.textHi).width('100%')
          Row({ space: 14 }) {
            Radio({ value: 'bing', group: 'searchProvider' })
              .checked(this.searchProvider === 'bing')
              .radioStyle({ checkedBackgroundColor: this.scheme.accent })
              .onChange((on: boolean) => { if (on) { this.searchProvider = 'bing'; this.autoSave(); } })
            Text('必应(免key)').fontSize(15).fontColor(this.scheme.textHi)
            Radio({ value: 'deepseek', group: 'searchProvider' })
              .checked(this.searchProvider === 'deepseek')
              .radioStyle({ checkedBackgroundColor: this.scheme.accent })
              .onChange((on: boolean) => { if (on) { this.searchProvider = 'deepseek'; this.autoSave(); } })
            Text('DeepSeek').fontSize(15).fontColor(this.scheme.textHi)
          }
          .width('100%')

          Text('搜索密钥').fontSize(14).fontColor(this.scheme.textHi).width('100%')
          TextInput({ text: this.searchApiKey, placeholder: 'DeepSeek 搜索 key（可选）' })
            .type(InputType.Password)
            .width('100%')
            .backgroundColor(this.scheme.glassBgStrong)
            .fontColor(this.scheme.textHi)
            .placeholderColor(this.scheme.textLow)
            .borderRadius(12)
            .onChange((v: string) => { this.searchApiKey = v; this.autoSave(); })

          Text('必应免密钥；DeepSeek 搜索若留空且大模型为官方直连，将自动复用大模型密钥。是否搜索由 agent 在对话中自主决定')
            .fontSize(12).fontColor(this.scheme.textLow).width('100%')
        }
        .glassCard(this.scheme)

        // ===== 技能路由卡片：自动路由开关 =====
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Text('技能自动路由').fontSize(15).fontColor(this.scheme.textHi).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.autoRoute })
              .selectedColor(this.scheme.accent)
              .onChange((on: boolean) => { this.autoRoute = on; this.autoSave(); })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text('关=仅 @名字 手动触发技能')
            .fontSize(12).fontColor(this.scheme.textLow).width('100%')
        }
        .glassCard(this.scheme)

        // ===== 屏幕感知与云开输入法卡片 =====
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

        // ===== 技能库入口 =====
        Row() {
          Text('技能库').fontSize(15).fontColor(this.scheme.textHi)
          Blank()
          Text('›').fontSize(20).fontColor(this.scheme.accent)
        }
        .padding({ left: 16, right: 16, top: 14, bottom: 14 })
        // Row 不能用 @Extend(Column) 的 glassCard()，内联相同样式
        .borderRadius(ThemeTokens.R_CARD)
        .backgroundColor(this.scheme.glassBg)
        .backdropBlur(ThemeTokens.BLUR_CARD)
        .border({ width: ThemeTokens.BORDER_W, color: this.scheme.glassBorder })
        .shadow({ radius: 28, color: '#40000000', offsetY: 8 })
        .width('100%')
        .onClick(() => {
          router.pushUrl({ url: 'pages/SkillManage' });
        })

        Button('保存', { type: ButtonType.Capsule })
          .width('100%')
          .height(46)
          .fontSize(17)
          .fontColor('#FFFFFF')
          .backgroundColor(this.scheme.accent)
          .onClick(() => {
            this.save();
          })

        // ===== 关于卡片 =====
        Column({ space: 6 }) {
          Text(APP_NAME)
            .fontSize(18)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.scheme.textHi)
            .fontFamily('Sora, HarmonyOS Sans')
          Text('一个安静的 AI 对话空间')
            .fontSize(12)
            .fontColor(this.scheme.textMid)
          Text(`版本 ${this.versionName}`)
            .fontSize(10.5)
            .fontColor(this.scheme.textLow)
        }
        .alignItems(HorizontalAlign.Center)
        .padding(16)
        .width('100%')
      }
      .padding({ left: 18, right: 18, bottom: 40 })
      .width('100%')
    }
    .scrollable(ScrollDirection.Vertical)
    .width('100%')
    .height('100%')
    }
    .width('100%')
    .height('100%')
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
