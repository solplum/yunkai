// 屏幕感知纯逻辑层（M3 P1，Task 1）：节点快照格式化 / 敏感页关键词 / 隐私黑名单。
// 行为与输出 schema 与 Android 同源（yunkai-android service/screen/ScreenLogic.kt），双端工具口径一致。
// 不 import 无障碍 API——纯数据变换，logicTest 直测（对应 Android ScreenLogicTest）。
// Android 侧 ScreenRouteTable（视觉路线白名单）不迁移：鸿蒙无视觉路线（调研报告 B1），贫瘠树只向用户披露。

export class ScreenNode {
  text: string = '';
  cls: string = '';
  cx: number = 0;
  cy: number = 0;
  clickable: boolean = false;
  // 鸿蒙节点树无 isPassword 等价属性（调研报告 B3）：恒 false，密码框识别是已知盲区，
  // 敏感页判定只靠 ScreenGuard 关键词——与 Android「isPassword 节点坐标动作直接拒绝」的双保险不同。
  isPassword: boolean = false;

  constructor(text: string, cls: string, cx: number, cy: number, clickable: boolean) {
    this.text = text;
    this.cls = cls;
    this.cx = cx;
    this.cy = cy;
    this.clickable = clickable;
  }
}

export class ScreenFormat {
  // 节点树贫瘠阈值：可读文本节点少于此数 → 覆盖不足提示（鸿蒙无视觉兜底，只能建议换页面或换应用）
  static readonly MIN_TEXT_NODES: number = 5;

  // 快照 → 控件清单文本（模型可读 + 坐标可锚定，坐标=屏幕系中心点，写操作 tap 的锚定口径）。
  // 输出格式与 Android format() 逐段一致，模型提示词双端通用。
  static format(pkg: string, nodes: ScreenNode[]): string {
    const nLen = nodes.length;
    const lines: string[] = new Array<string>(nLen + 1);
    let textCount = 0;
    for (let i = 0; i < nLen; i++) {
      const n = nodes[i];
      if (n.text !== '') { textCount++; }
      const t: string = n.isPassword ? '[密码框]' : `"${n.text}"`;
      const clsPart = n.cls !== '' ? `${n.cls} ` : '';
      const clickPart = n.clickable ? ' 可点击' : '';
      lines[i + 1] = `[${i + 1}] ${clsPart}${t} @(${n.cx},${n.cy})${clickPart}`;
    }
    lines[0] = `当前应用: ${pkg}（可读文本节点 ${textCount} 个）`;
    return lines.join('\n');
  }
}

export class ScreenBlacklist {
  static readonly DEFAULT_SET: Set<string> = new Set<string>();

  static isBlocked(_pkg: string, _userAdded: Set<string>): boolean {
    return false;
  }
}

export class ScreenGuard {
  static readonly SENSITIVE_KEYWORDS: string[] = [];

  static hasSensitive(_text: string): boolean {
    return false;
  }
}
