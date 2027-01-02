import { AbilityConstant, Configuration, UIAbility, Want } from '@kit.AbilityKit';
import { accessibility } from '@kit.AccessibilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window, font, KeyboardAvoidMode } from '@kit.ArkUI';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { SkillRepo } from '../store/SkillRepo';
import { ConfigStore } from '../store/ConfigStore';
import {
  MOTION_SYSTEM,
  THEME_SYSTEM,
  applyReducedMotion,
  applySkinAndTheme,
  applySkinTokens,
  configIsDark
} from '../common/ThemeMode';
import { THEME_ID_DEFAULT } from '../theme/Schemes';
import { Migrator, LegacyRow } from '../memory/Migrator';
import { MemoryStore } from '../memory/MemoryStore';
import { TaskOperationRepo } from '../store/TaskOperationRepo';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  private readonly onAnimReduceChange = (enabled: boolean): void => {
    const mode: string = AppStorage.get<string>('reduceMotion') ?? MOTION_SYSTEM;
    applyReducedMotion(mode, enabled);
  };

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    try {
      accessibility.onAnimationReduceStateChange(this.onAnimReduceChange);
    } catch (_e) {
      // Accessibility listener unavailable on minimal runtimes.
    }
    SkillRepo.seedBuiltins(this.context).catch((err: Error) => {
      hilog.error(DOMAIN, 'testTag', 'seedBuiltins failed: %{public}s', err.message);
    });
    this.migrateLegacyMemory().catch((err: Error) => {
      hilog.error(DOMAIN, 'testTag', 'migrate legacy memory failed: %{public}s', err.message);
    });
    TaskOperationRepo.resolveAllUnknown(this.context).catch((err: Error) => {
      hilog.error(DOMAIN, 'testTag', 'resolveAllUnknown failed: %{public}s', err.message);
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
    if (!(await store.hasLegacyRows())) {
      await store.migrationWrite(rows);
    }
    await fs.rename(legacyPath, bakPath);
    hilog.info(DOMAIN, 'testTag', 'legacy memory migrated');
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
    try {
      accessibility.offAnimationReduceStateChange(this.onAnimReduceChange);
    } catch (_e) {
      // Ignore if listener was not registered.
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    try {
      font.registerFont({ familyName: 'Sora', familySrc: $rawfile('fonts/Sora.ttf') });
    } catch (e) { /* Font optional */ }

    const themeMode: string = ConfigStore.getThemeModeSync(this.context);
    const activeThemeId: string = ConfigStore.getActiveThemeIdSync(this.context);
    const customThemesJson: string = ConfigStore.getCustomThemesJsonSync(this.context);
    const reduceMotion: string = ConfigStore.getReduceMotionSync(this.context);
    AppStorage.setOrCreate('themeMode', themeMode);
    applyReducedMotion(reduceMotion);
    // Apply before loadContent so Frame 1 reflects saved theme.
    applySkinAndTheme(this.context, themeMode, activeThemeId, customThemesJson);

    windowStage.getMainWindowSync().setWindowLayoutFullScreen(true);

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      windowStage.getMainWindowSync().getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });

    // Apply again immediately after loadContent (SDK requires loaded UIAbility window for setColorMode).
    applySkinAndTheme(this.context, themeMode, activeThemeId, customThemesJson);

    const win = windowStage.getMainWindowSync();
    const topPx = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height;
    const navPx = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR).bottomRect.height;
    AppStorage.setOrCreate('statusBarH', px2vp(topPx));
    AppStorage.setOrCreate('navBarH', px2vp(navPx));
  }

  onWindowStageDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  // NEVER call setColorMode or applySkinAndTheme inside onConfigurationUpdate (causes RangeError recursion).
  onConfigurationUpdate(newConfig: Configuration): void {
    const mode: string | undefined = AppStorage.get<string>('themeMode');
    if (mode === undefined || mode === THEME_SYSTEM) {
      const activeThemeId: string = AppStorage.get<string>('activeThemeId') ?? THEME_ID_DEFAULT;
      const dark: boolean = configIsDark(newConfig.colorMode);
      AppStorage.setOrCreate('colorMode', dark ? ColorMode.DARK : ColorMode.LIGHT);
      applySkinTokens(activeThemeId, dark);
    }
  }

  onForeground(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
    const mode: string = AppStorage.get<string>('reduceMotion') ?? MOTION_SYSTEM;
    applyReducedMotion(mode);
    AppStorage.setOrCreate('ykResumeAt', Date.now());
  }

  onBackground(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}
