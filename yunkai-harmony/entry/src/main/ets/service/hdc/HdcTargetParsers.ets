import { util } from '@kit.ArkTS';

export interface InstalledAppEntry {
  label: string;
  bundle: string;
}

interface BmSkillInfo {
  actions?: string[];
  entities?: string[];
}

interface BmAbilityInfo {
  name?: string;
  skills?: BmSkillInfo[];
}

interface BmHapModuleInfo {
  moduleName?: string;
  mainElement?: string;
  mainElementName?: string;
  abilityInfos?: BmAbilityInfo[];
}

interface BmDumpJson {
  entryModuleName?: string;
  hapModuleInfos?: BmHapModuleInfo[];
}

const KNOWN_HARMONY_APP_LABELS: Record<string, string> = {
  'com.tencent.hm.qqmusic': 'QQ音乐',
  'com.tencent.qqmusic.hmos': 'QQ音乐',
  'com.netease.cloudmusic.hm': '网易云音乐',
  'com.netease.cloudmusic.hmos': '网易云音乐',
  'com.huawei.hmsapp.music': '华为音乐',
  'com.huawei.hmos.music': '华为音乐',
  'com.kugou.hm.music': '酷狗音乐',
  'com.kugou.hmmusic': '酷狗音乐',
  'com.kuwo.hm.music': '酷我音乐',
  'com.soda.hm.music': '汽水音乐',
  'com.luna.hm.music': '汽水音乐',
  'com.tencent.wechat': '微信',
  'com.tencent.mqq': 'QQ',
  'com.ss.hm.ugc.aweme': '抖音',
  'com.kuaishou.hmapp': '快手',
  'com.xingin.xhs_hos': '小红书',
  'com.bilibili.app.in': '哔哩哔哩',
  'com.huawei.hmos.settings': '设置',
  'com.huawei.hmos.browser': '浏览器',
  'com.quark.ohosbrowser': '夸克浏览器',
  'com.huawei.hmos.camera': '相机',
  'com.huawei.hmos.photos': '图库',
  'com.huawei.hmos.files': '文件管理',
  'com.huawei.hmos.calendardata': '日历',
  'com.huawei.hmos.clock': '时钟',
  'com.huawei.hmos.notepad': '备忘录',
  'com.huawei.hmos.contacts': '联系人',
  'com.alipay.mobile.client': '支付宝',
  'com.taobao.taobao4hmos': '淘宝',
  'com.jd.hm.mall': '京东',
  'com.meituan.retail.v.harmony': '美团',
  'com.sankuai.hmeituan': '美团',
  'com.meituan.takeaway': '美团外卖',
  'com.tencent.tmgp.sgame.hw': '王者荣耀',
  'com.baidu.hm.map': '百度地图',
  'com.amap.hmapp': '高德地图'
};

const RE_BUNDLE_NAME: RegExp = /^[a-zA-Z0-9][a-zA-Z0-9_.-]{1,200}$/;
const RE_ABILITY_NAME: RegExp = /^[a-zA-Z0-9_.-]+$/;
const RE_DISPLAY_IDS: RegExp = /(?:^\s*DisplayId\s*[:=]\s*(\d+)\s*$|^-+\s*Display ID:\s*(\d+)\s*-+$)/gim;
const RE_FG_BUNDLE: RegExp = /bundle name \[([^\]]+)\][\s\S]{0,200}?state #FOREGROUND/;
const RE_MAIN_EL: RegExp = /"mainElement"\s*:\s*"([^"]+)"/;
const RE_MAIN_EL_NAME: RegExp = /"mainElementName"\s*:\s*"([^"]+)"/;
const RE_ENTRY_AB: RegExp = /"name"\s*:\s*"([^"]*EntryAbility[^"]*)"/;
const RE_MAIN_AB: RegExp = /"name"\s*:\s*"([^"]*MainAbility[^"]*)"/;

export function isValidBundleName(raw: string): boolean {
  return RE_BUNDLE_NAME.test(raw);
}

export function shellQuote(raw: string): string {
  return "'" + raw.replace(/'/g, "'\\''") + "'";
}

export function parseInstalledApps(rawOut: string): InstalledAppEntry[] {
  const seen = new Set<string>();
  const out: InstalledAppEntry[] = [];
  const lines = rawOut.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const trimmed = lines[i].trim();
    if (trimmed === '' || !trimmed.includes('.') || trimmed.includes(':') || trimmed.includes(' ')) {
      continue;
    }
    if (!isValidBundleName(trimmed) || seen.has(trimmed)) {
      continue;
    }
    seen.add(trimmed);
    const knownLabel = KNOWN_HARMONY_APP_LABELS[trimmed];
    out.push({
      label: knownLabel !== undefined ? knownLabel : trimmed,
      bundle: trimmed
    });
  }
  return out;
}

function isSafeAbilityName(name: string): boolean {
  return name !== '' && RE_ABILITY_NAME.test(name);
}

export function extractMainAbilityName(bmDumpOut: string): string {
  const braceIdx = bmDumpOut.indexOf('{');
  if (braceIdx >= 0) {
    try {
      const parsed = JSON.parse(bmDumpOut.slice(braceIdx)) as BmDumpJson;
      const modules = parsed.hapModuleInfos;
      if (Array.isArray(modules)) {
        const entryMod = typeof parsed.entryModuleName === 'string' ? parsed.entryModuleName : '';
        let fallbackHome = '';
        let fallbackMainEl = '';
        for (let m = 0; m < modules.length; m++) {
          const mod = modules[m];
          const isEntry = entryMod !== '' && mod.moduleName === entryMod;
          const mainEl = typeof mod.mainElement === 'string' ? mod.mainElement.trim()
            : (typeof mod.mainElementName === 'string' ? mod.mainElementName.trim() : '');
          if (fallbackMainEl === '' && isSafeAbilityName(mainEl)) {
            fallbackMainEl = mainEl;
          }
          const abilities = mod.abilityInfos;
          if (!Array.isArray(abilities)) {
            continue;
          }
          for (let a = 0; a < abilities.length; a++) {
            const ab = abilities[a];
            const name = typeof ab.name === 'string' ? ab.name.trim() : '';
            if (!isSafeAbilityName(name)) {
              continue;
            }
            const skills = ab.skills;
            if (!Array.isArray(skills)) {
              continue;
            }
            for (let s = 0; s < skills.length; s++) {
              const sk = skills[s];
              const actions = sk.actions;
              const entities = sk.entities;
              if (Array.isArray(actions) && actions.includes('action.system.home') &&
                (!Array.isArray(entities) || entities.length === 0 || entities.includes('entity.system.home'))) {
                if (isEntry) {
                  return name;
                }
                if (fallbackHome === '') {
                  fallbackHome = name;
                }
              }
            }
          }
        }
        if (fallbackHome !== '') {
          return fallbackHome;
        }
        if (fallbackMainEl !== '') {
          return fallbackMainEl;
        }
      }
    } catch (_e) {
      // Fall through to regex extraction for truncated or non-JSON outputs.
    }
  }
  const mMain = RE_MAIN_EL.exec(bmDumpOut);
  if (mMain !== null && isSafeAbilityName(mMain[1].trim())) {
    return mMain[1].trim();
  }
  const mMainName = RE_MAIN_EL_NAME.exec(bmDumpOut);
  if (mMainName !== null && isSafeAbilityName(mMainName[1].trim())) {
    return mMainName[1].trim();
  }
  const mEntry = RE_ENTRY_AB.exec(bmDumpOut);
  if (mEntry !== null && isSafeAbilityName(mEntry[1].trim())) {
    return mEntry[1].trim();
  }
  const mMainAb = RE_MAIN_AB.exec(bmDumpOut);
  if (mMainAb !== null && isSafeAbilityName(mMainAb[1].trim())) {
    return mMainAb[1].trim();
  }
  return 'EntryAbility';
}

export function parseDisplayIds(dispOut: string): number[] {
  const ids: number[] = [];
  RE_DISPLAY_IDS.lastIndex = 0;
  let m: RegExpExecArray | null = RE_DISPLAY_IDS.exec(dispOut);
  while (m !== null) {
    const rawId = m[1] !== undefined && m[1] !== '' ? m[1] : m[2];
    if (rawId !== undefined && rawId !== '') {
      const val = parseInt(rawId, 10);
      if (Number.isInteger(val) && val >= 0 && !ids.includes(val)) {
        ids.push(val);
      }
    }
    m = RE_DISPLAY_IDS.exec(dispOut);
  }
  return ids;
}

export function parseForegroundBundle(dumpOut: string): string {
  const m = RE_FG_BUNDLE.exec(dumpOut);
  return m !== null ? m[1].trim() : '';
}

export function hasValidImageHeader(bytes: Uint8Array): boolean {
  if (bytes.length <= 1024) {
    return false;
  }
  const isPng = bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
  const isJpeg = bytes[0] === 0xff && bytes[1] === 0xd8;
  return isPng || isJpeg;
}

// Validates PNG/JPEG magic and minimum decoded size by decoding ONLY the first 8 base64 chars
// (avoids decoding a multi-MB screenshot just to inspect 4 header bytes).
export function hasValidImageBase64Header(cleanB64: string, b64: util.Base64Helper): boolean {
  if (cleanB64.length < 1368 || (cleanB64.length % 4) !== 0) {
    return false;
  }
  const pad = cleanB64.endsWith('==') ? 2 : (cleanB64.endsWith('=') ? 1 : 0);
  const decodedLen = Math.floor((cleanB64.length * 3) / 4) - pad;
  if (decodedLen <= 1024) {
    return false;
  }
  let head: Uint8Array;
  try {
    head = b64.decodeSync(cleanB64.slice(0, 8));
  } catch (_e) {
    return false;
  }
  if (head.length < 4) {
    return false;
  }
  const isPng = head[0] === 0x89 && head[1] === 0x50 && head[2] === 0x4e && head[3] === 0x47;
  const isJpeg = head[0] === 0xff && head[1] === 0xd8;
  return isPng || isJpeg;
}

export function stripAsciiWhitespace(s: string): string {
  if (s.indexOf('\n') < 0 && s.indexOf('\r') < 0 && s.indexOf(' ') < 0 && s.indexOf('\t') < 0) {
    return s;
  }
  return s.replace(/\s+/g, '');
}
