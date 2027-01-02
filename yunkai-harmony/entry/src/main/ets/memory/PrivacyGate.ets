// 隐私闸门（忆枢协议 §5，写入前置）。ArkTS 侧同构移植，与 Kotlin PrivacyGate.kt 逐行对齐。
//
// 三类检测模式（§5.1，与 vectors/privacy_cases.json patterns 逐字一致）：
// - secret：`(密码|口令|passwd|password|pwd|api[\s_-]?key|secret|密钥)[^\n]{0,20}[:：=为是]\s*\S+`
// - idnum：`[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx]`
// - bankcard：`(?<![0-9A-Za-z_])\d{16,19}(?![0-9A-Za-z_])` 经 Luhn 校验（ASCII 词边界）。
//
// 挡位矩阵（§5.2）：strict 全拒 / standard 放 secret 拒 idnum·bankcard / free 全放。

function luhnValidRange(text: string, start: number, end: number): boolean {
  if (end <= start) { return false; }
  let sum = 0;
  let alt = false;
  for (let i = end - 1; i >= start; i--) {
    const c = text.charCodeAt(i);
    if (c < 0x30 || c > 0x39) { return false; }
    let d = c - 0x30;
    if (alt) {
      d *= 2;
      if (d > 9) { d -= 9; }
    }
    sum += d;
    alt = !alt;
  }
  return sum % 10 === 0;
}

export class PrivacyGate {
  static readonly SECRET: string = 'secret';
  static readonly IDNUM: string = 'idnum';
  static readonly BANKCARD: string = 'bankcard';

  private static readonly CATEGORIES: string[] = [PrivacyGate.SECRET, PrivacyGate.IDNUM, PrivacyGate.BANKCARD];
  private static readonly SECRET_PATTERN: RegExp =
    new RegExp('(密码|口令|passwd|password|pwd|api[\\s_-]?key|secret|密钥)[^\\n]{0,20}[:：=为是]\\s*\\S+', 'i');
  private static readonly SECRET_PATTERN_G: RegExp =
    new RegExp('(密码|口令|passwd|password|pwd|api[\\s_-]?key|secret|密钥)[^\\n]{0,20}[:：=为是]\\s*\\S+', 'gi');

  private static readonly IDNUM_PATTERN: RegExp =
    new RegExp('[1-9]\\d{5}(?:19|20)\\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01])\\d{3}[\\dXx]');
  private static readonly IDNUM_PATTERN_G: RegExp =
    new RegExp('[1-9]\\d{5}(?:19|20)\\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01])\\d{3}[\\dXx]', 'g');
  private static readonly BANKCARD_PATTERN_G: RegExp =
    new RegExp('(?<![0-9A-Za-z_])\\d{16,19}(?![0-9A-Za-z_])', 'g');

  // 标准银行卡 Luhn 校验（模 10 加权，自右起偶数位翻倍）；非数字字符或空串判假
  static luhnValid(digits: string): boolean {
    return luhnValidRange(digits, 0, digits.length);
  }

  private static hasBankcardFast(text: string): boolean {
    PrivacyGate.BANKCARD_PATTERN_G.lastIndex = 0;
    let m: RegExpExecArray | null = PrivacyGate.BANKCARD_PATTERN_G.exec(text);
    while (m !== null) {
      if (luhnValidRange(m[0], 0, m[0].length)) { return true; }
      m = PrivacyGate.BANKCARD_PATTERN_G.exec(text);
    }
    return false;
  }

  private static redactBankcardFast(text: string): string {
    PrivacyGate.BANKCARD_PATTERN_G.lastIndex = 0;
    let m: RegExpExecArray | null = PrivacyGate.BANKCARD_PATTERN_G.exec(text);
    if (m === null) { return text; }
    let out = '';
    let last = 0;
    let changed = false;
    while (m !== null) {
      if (luhnValidRange(m[0], 0, m[0].length)) {
        out += text.slice(last, m.index) + '[redacted-bankcard]';
        last = m.index + m[0].length;
        changed = true;
      }
      m = PrivacyGate.BANKCARD_PATTERN_G.exec(text);
    }
    return changed ? out + text.slice(last) : text;
  }

  private static hasIdNumFast(text: string): boolean {
    return PrivacyGate.IDNUM_PATTERN.test(text);
  }

  private static redactIdNumFast(text: string): string {
    PrivacyGate.IDNUM_PATTERN_G.lastIndex = 0;
    return text.replace(PrivacyGate.IDNUM_PATTERN_G, '[redacted-idnum]');
  }

  private static matches(category: string, text: string): boolean {
    if (category === PrivacyGate.SECRET) {
      return PrivacyGate.SECRET_PATTERN.test(text);
    }
    if (category === PrivacyGate.IDNUM) {
      return PrivacyGate.hasIdNumFast(text);
    }
    return PrivacyGate.hasBankcardFast(text);
  }

  // 检测文本命中的类别，固定顺序 [secret, idnum, bankcard]（与对拍用例 expected_hits 一致）
  static detect(text: string): string[] {
    const hits: string[] = [];
    for (const category of PrivacyGate.CATEGORIES) {
      if (PrivacyGate.matches(category, text)) { hits.push(category); }
    }
    return hits;
  }

  // 三挡矩阵判定：命中且该挡位拒绝 → 返回首个被拒类别；放行返回 null。
  static check(content: string, gear: string): string | null {
    if (gear !== 'strict' && gear !== 'standard') { return null; }
    if (gear === 'strict' && PrivacyGate.SECRET_PATTERN.test(content)) { return PrivacyGate.SECRET; }
    if (PrivacyGate.hasIdNumFast(content)) { return PrivacyGate.IDNUM; }
    if (PrivacyGate.hasBankcardFast(content)) { return PrivacyGate.BANKCARD; }
    return null;
  }

  // 转录脱敏（协议 §5.3）：命中该挡位拒绝类别的片段以占位符整体替换；
  // 顺序固定 [secret, idnum, bankcard]，bankcard 仅替换过 Luhn 的数字段；未知挡位回退 free。
  static redact(text: string, gear: string): string {
    if ((gear !== 'strict' && gear !== 'standard') || text === '') { return text; }
    let t = text;
    if (gear === 'strict') {
      PrivacyGate.SECRET_PATTERN_G.lastIndex = 0;
      t = t.replace(PrivacyGate.SECRET_PATTERN_G, '[redacted-secret]');
    }
    t = PrivacyGate.redactIdNumFast(t);
    t = PrivacyGate.redactBankcardFast(t);
    return t;
  }
}
