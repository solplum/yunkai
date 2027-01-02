// 配置存取：preferences 'appConfig'，敏感字段经 HUKS SecretCipher 落盘为 enc:v1: 密文
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AppConfig } from '../model/Types';
import { decodeStoredSecret, HuksAesGcmSecretCipher, SecretCipher } from './SecretCipher';

export const PREF_APP_CONFIG: string = 'appConfig';

export class ConfigStore {
  private static opQueue: Promise<void> = Promise.resolve();

  private static enqueue<T>(fn: () => Promise<T>): Promise<T> {
    const next = ConfigStore.opQueue.then(fn, fn);
    ConfigStore.opQueue = next.then((): void => {}, (): void => {});
    return next;
  }

  static async load(ctx: common.Context, cipher: SecretCipher = HuksAesGcmSecretCipher.instance): Promise<AppConfig> {
    return await ConfigStore.enqueue<AppConfig>(async (): Promise<AppConfig> => {
      const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
      const c = new AppConfig();
      c.baseUrl = (await p.get('baseUrl', '')) as string;
      const rawApiKey = (await p.get('apiKey', '')) as string;
      const apiDecoded = await decodeStoredSecret(rawApiKey, cipher);
      c.apiKey = apiDecoded.value;
      c.apiKeyDecryptFailed = apiDecoded.decryptFailed;

      c.apiProtocol = ConfigStore.sanitizeProtocol((await p.get('apiProtocol', 'auto')) as string);
      c.model = (await p.get('model', '')) as string;
      c.visionModel = (await p.get('visionModel', '')) as string;
      c.lightModel = (await p.get('lightModel', '')) as string;
      c.longModel = (await p.get('longModel', 'glm-4.7')) as string;
      c.autoRoute = (await p.get('autoRoute', true)) as boolean;
      c.searchMode = (await p.get('searchMode', 'auto')) as string;
      const sp = (await p.get('searchProvider', 'bing')) as string;
      c.searchProvider = sp === 'deepseek' ? 'deepseek' : 'bing';

      const rawSearchKey = (await p.get('searchApiKey', '')) as string;
      const searchDecoded = await decodeStoredSecret(rawSearchKey, cipher);
      c.searchApiKey = searchDecoded.value;
      c.searchKeyDecryptFailed = searchDecoded.decryptFailed;

      c.memoryGear = (await p.get('memoryGear', 'free')) as string;
      c.maxSteps = ConfigStore.sanitizeMaxSteps((await p.get('maxSteps', 50)) as number);
      c.imeSecurityMode = ConfigStore.sanitizeImeMode((await p.get('imeSecurityMode', 'FULL')) as string);
      c.hdcDirectEndpoint = (await p.get('hdcDirectEndpoint', '')) as string;
      c.relayUrl = (await p.get('relayUrl', '')) as string;
      const rawRelayToken = (await p.get('relayToken', '')) as string;
      const relayDecoded = await decodeStoredSecret(rawRelayToken, cipher);
      c.relayToken = relayDecoded.value;
      c.relayTokenDecryptFailed = relayDecoded.decryptFailed;
      c.screenBlacklistRaw = (await p.get('screenBlacklistRaw', '')) as string;

      let dirty = false;
      if (apiDecoded.needsMigration && c.apiKey !== '') {
        const currentRaw = (await p.get('apiKey', '')) as string;
        if (currentRaw === rawApiKey) {
          await p.put('apiKey', await cipher.encrypt(c.apiKey));
          dirty = true;
        }
      }
      if (searchDecoded.needsMigration && c.searchApiKey !== '') {
        const currentRawSearch = (await p.get('searchApiKey', '')) as string;
        if (currentRawSearch === rawSearchKey) {
          await p.put('searchApiKey', await cipher.encrypt(c.searchApiKey));
          dirty = true;
        }
      }
      if (relayDecoded.needsMigration && c.relayToken !== '') {
        const currentRawRelay = (await p.get('relayToken', '')) as string;
        if (currentRawRelay === rawRelayToken) {
          await p.put('relayToken', await cipher.encrypt(c.relayToken));
          dirty = true;
        }
      }
      if (dirty) {
        await p.flush();
      }
      return c;
    });
  }

  static async save(ctx: common.Context, cfg: AppConfig, cipher: SecretCipher = HuksAesGcmSecretCipher.instance): Promise<void> {
    return await ConfigStore.enqueue<void>(async (): Promise<void> => {
      // Encrypt secrets BEFORE mutating any Preferences field so an encryption failure leaves prior config intact.
      const encApiKey = cfg.apiKey !== '' ? await cipher.encrypt(cfg.apiKey) : '';
      const encSearchKey = cfg.searchApiKey !== '' ? await cipher.encrypt(cfg.searchApiKey) : '';
      const encRelayToken = cfg.relayToken !== '' ? await cipher.encrypt(cfg.relayToken) : '';

      const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
      await p.put('baseUrl', cfg.baseUrl);
      if (!(cfg.apiKey === '' && cfg.apiKeyDecryptFailed)) {
        await p.put('apiKey', encApiKey);
      }
      await p.put('apiProtocol', ConfigStore.sanitizeProtocol(cfg.apiProtocol));
      await p.put('model', cfg.model);
      await p.put('visionModel', cfg.visionModel);
      await p.put('lightModel', cfg.lightModel);
      await p.put('longModel', cfg.longModel);
      await p.put('autoRoute', cfg.autoRoute);
      await p.put('searchMode', cfg.searchMode);
      await p.put('searchProvider', cfg.searchProvider);
      if (!(cfg.searchApiKey === '' && cfg.searchKeyDecryptFailed)) {
        await p.put('searchApiKey', encSearchKey);
      }
      await p.put('memoryGear', cfg.memoryGear);
      await p.put('maxSteps', ConfigStore.sanitizeMaxSteps(cfg.maxSteps));
      await p.put('hdcDirectEndpoint', cfg.hdcDirectEndpoint);
      await p.put('relayUrl', cfg.relayUrl);
      if (!(cfg.relayToken === '' && cfg.relayTokenDecryptFailed)) {
        await p.put('relayToken', encRelayToken);
      }
      await p.put('screenBlacklistRaw', cfg.screenBlacklistRaw);
      await p.flush();
    });
  }

  static sanitizeProtocol(raw: string): string {
    const norm = raw.trim().toLowerCase();
    if (norm === 'openai' || norm === 'anthropic' || norm === 'gemini') {
      return norm;
    }
    return 'auto';
  }

  static getThemeModeSync(ctx: common.Context): string {
    const p: preferences.Preferences = preferences.getPreferencesSync(ctx, { name: PREF_APP_CONFIG });
    return p.getSync('themeMode', 'system') as string;
  }

  static async setThemeMode(ctx: common.Context, mode: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    await p.put('themeMode', mode);
    await p.flush();
  }

  static getSkinIdSync(ctx: common.Context): string {
    const p: preferences.Preferences = preferences.getPreferencesSync(ctx, { name: PREF_APP_CONFIG });
    return p.getSync('skinId', 'clear') as string;
  }

  static async setSkinId(ctx: common.Context, skinId: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    await p.put('skinId', skinId);
    await p.flush();
  }

  static async getWallpaper(ctx: common.Context): Promise<string> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    return (await p.get('wallpaper', '')) as string;
  }

  static async setWallpaper(ctx: common.Context, path: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    await p.put('wallpaper', path);
    await p.flush();
  }

  static async getMemoryGear(ctx: common.Context): Promise<string> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    return (await p.get('memoryGear', 'free')) as string;
  }

  static async setMemoryGear(ctx: common.Context, gear: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    await p.put('memoryGear', gear);
    await p.flush();
  }

  static async getMaxSteps(ctx: common.Context): Promise<number> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    return ConfigStore.sanitizeMaxSteps((await p.get('maxSteps', 50)) as number);
  }

  static async setMaxSteps(ctx: common.Context, steps: number): Promise<void> {
    const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
    await p.put('maxSteps', ConfigStore.sanitizeMaxSteps(steps));
    await p.flush();
  }

  static sanitizeMaxSteps(v: number): number {
    return (v === 10 || v === 25 || v === 50 || v === 100) ? v : 50;
  }

  static sanitizeImeMode(raw: string): string {
    return raw.trim().toUpperCase() === 'BASIC' ? 'BASIC' : 'FULL';
  }

  static async getImeSecurityMode(ctx: common.Context): Promise<string> {
    return await ConfigStore.enqueue<string>(async (): Promise<string> => {
      const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
      return ConfigStore.sanitizeImeMode((await p.get('imeSecurityMode', 'FULL')) as string);
    });
  }

  // Evicts in-process Preferences cache first so :inputMethod extension process reads latest disk value.
  static async getImeSecurityModeFresh(ctx: common.Context): Promise<string> {
    return await ConfigStore.enqueue<string>(async (): Promise<string> => {
      try {
        await preferences.removePreferencesFromCache(ctx, PREF_APP_CONFIG);
      } catch (_e) {
        // Ignore if not yet cached in this process.
      }
      const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
      return ConfigStore.sanitizeImeMode((await p.get('imeSecurityMode', 'FULL')) as string);
    });
  }

  static async setImeSecurityMode(ctx: common.Context, mode: string): Promise<string> {
    return await ConfigStore.enqueue<string>(async (): Promise<string> => {
      const clean = ConfigStore.sanitizeImeMode(mode);
      const p = await preferences.getPreferences(ctx, PREF_APP_CONFIG);
      await p.put('imeSecurityMode', clean);
      await p.flush();
      return clean;
    });
  }
}
