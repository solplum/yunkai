import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window, font, KeyboardAvoidMode } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { SkillRepo } from '../store/SkillRepo';
import { ConfigStore } from '../store/ConfigStore';
import { applySkinAndTheme, applySkinTokens, configIsDark, THEME_SYSTEM } from '../common/ThemeMode';
import { Migrator, LegacyRow } from '../memory/Migrator';
import { MemoryStore } from '../memory/MemoryStore';
import { TaskOperationRepo } from '../store/TaskOperationRepo';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    // 首启播种内置技能 eli5 / 狗头军师（幂等：无同名行才插；失败不影响启动）
    SkillRepo.seedBuiltins(this.context).catch((err: Error) => {
      hilog.error(DOMAIN, 'testTag', 'seedBuiltins failed: %{public}s', err.message);
    });
    // 忆枢旧数据迁移（协议 §1.5，一次性）：filesDir/agent_memory.json 存在且无 .bak →
    // KV 迁入 archival（source=legacy-m2）→ 原文件改名 .bak（损坏文件也改名，视为空库）。
    // 幂等：.bak 已存在即跳过；失败不影响启动（下轮再试）
    this.migrateLegacyMemory().catch((err: Error) => {
      hilog.error(DOMAIN, 'testTag', 'migrate legacy memory failed: %{public}s', err.message);
    });
    TaskOperationRepo.ensureRecovered(this.context).catch((err: Error) => {
      hilog.error(DOMAIN, 'testTag', 'recoverCrashedToUnknown failed: %{public}s', err.message);
    });
  }

  private async migrateLegacyMemory(): Promise<void> {
    const legacyPath: string = this.context.filesDir + '/agent_memory.json';
    const bakPath: string = legacyPath + '.bak';
    if (!(await fs.access(legacyPath)) || await fs.access(bakPath)) {
      return;
    }
    const stat: fs.Stat = await fs.stat(legacyPath);
    const file: fs.File = await fs.open(legacyPath, fs.OpenMode.READ_ONLY);
    let text: string = '';
    try {
      const buf: ArrayBuffer = new ArrayBuffer(stat.size);
      await fs.read(file.fd, buf);
      text = new util.TextDecoder('utf-8').decodeToString(new Uint8Array(buf));
    } finally {
      await fs.close(file);
    }
    const store = await MemoryStore.create(this.context);
    const rows: LegacyRow[] = Migrator.migrate(text);
    // 幂等护栏（对齐 Android YunkaiApp）：库里已有 legacy-m2 行 = 上次迁移写入成功但
    // 文件改名失败的部分成功态，跳过写入防重复行，仅完成改名收尾
    if (!(await store.hasLegacyRows())) {
      await store.migrationWrite(rows);
    }
    await fs.rename(legacyPath, bakPath);
    hilog.info(DOMAIN, 'testTag', 'legacy memory migrated');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    // Sora 字体注册（文件缺失时静默回落系统字体）
    try {
      font.registerFont({ familyName: 'Sora', familySrc: $rawfile('fonts/Sora.ttf') });
    } catch (e) { /* 字体缺失不致命 */ }

    // 主题档位（system/light/dark）+ 皮肤（clear|aurora）：同步读持久化配置。不用
    // Environment.envProp —— 环境变量只反映系统明暗，会把手动档覆盖掉
    const themeMode: string = ConfigStore.getThemeModeSync(this.context);
    const skinId: string = ConfigStore.getSkinIdSync(this.context);
    AppStorage.setOrCreate('themeMode', themeMode);
    // loadContent 之前先试一次：手动档想让首帧就是对的；此时窗口可能尚未就绪而被忽略（无害）
    applySkinAndTheme(this.context, themeMode, skinId);

    // 沉浸式：内容延伸到状态栏/导航条之下
    windowStage.getMainWindowSync().setWindowLayoutFullScreen(true);

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      // 键盘避让改压缩模式：默认 OFFSET 在全屏沉浸页上会整窗上抬——键盘弹起时输入坞
      // 连同标题一起被顶出屏（离线声明库实锤：OFFSET=「键盘抬起时页面上抬」）。
      // RESIZE 压缩页面高度，输入坞（margin 避让导航条）自然贴键盘上沿，其余内容不动。
      // 必须在 loadContent 成功后调：onWindowStageCreate 早期窗口 Uicontent 为空，
      // getUIContext() 会抛「window state is abnormal」启动即崩（09-30 模拟器实测）。
      // 注意：RESIZE 下 expandSafeArea(KEYBOARD, BOTTOM) 不生效；本页只用 SYSTEM 边缘，不受影响
      windowStage.getMainWindowSync().getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });

    // SDK 明示 setColorMode 的前置条件：窗口已创建且 UIAbility 页面已 loadContent ——
    // 故此处必须再应用一次。漏掉会退化成「$r 资源停在浅色档、AppStorage 已是 DARK」的半深色且零信号
    applySkinAndTheme(this.context, themeMode, skinId);

    const win = windowStage.getMainWindowSync();
    const topPx = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height;
    const navPx = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR).bottomRect.height;
    AppStorage.setOrCreate('statusBarH', px2vp(topPx));
    AppStorage.setOrCreate('navBarH', px2vp(navPx));
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  // 系统明暗切换：仅「跟随系统」档重算（手动档不受影响）。这里绝不能再调 setColorMode——
  // 回调本身就是 setColorMode 触发的，再调即无限递归栈溢出（jscrash RangeError 亲历）
  onConfigurationUpdate(newConfig: Configuration): void {
    const mode: string | undefined = AppStorage.get<string>('themeMode');
    if (mode === undefined || mode === THEME_SYSTEM) {
      const skinId: string | undefined = AppStorage.get<string>('skinId');
      const dark: boolean = configIsDark(newConfig.colorMode);
      AppStorage.setOrCreate('colorMode', dark ? ColorMode.DARK : ColorMode.LIGHT);
      applySkinTokens(skinId === undefined ? 'clear' : skinId, dark);
    }
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
    // 锁屏/后台中断信号：Chat 页 @Watch 到即对生成中轮次 fail-fast（见 Chat.onAppResume）
    AppStorage.setOrCreate('ykResumeAt', Date.now());
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}