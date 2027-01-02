---
name: theme
description: 声明式主题定制技能：用极简色值种子生成符合 WCAG AA 对比度护栏的高级白/高级黑衍生主题，并经原生主题工具热切换生效。用户提到换主题、定制配色、@theme 或改皮肤时使用。
---

# 主题定制（@theme）

## 你的任务

当用户描述想要的界面气质、颜色氛围或参考风格时，用声明式 `ThemeSpec` 色值种子设计一套低饱和、耐看、对比度安全的自定义主题，并通过原生主题工具直接保存到本地、按需立即切换。

## 可用工具

- `list_themes`：查看当前生效的主题 ID、内置基座（`default`）以及所有已保存的自定义主题。
- `save_theme`：校验并保存自定义主题；传入 `apply: true` 会立刻热切换当前界面。工具会自动执行 JSONC 剥离、极性检查与 WCAG 2.1 对比度修复，并返回最终对比度数值与 `adjustments` 调整明细。
- `apply_theme`：将已保存的主题或内置基座（`default`）设为当前生效主题。
- `delete_theme`：删除指定的自定义主题（若删除的是当前生效主题，会自动回退到 `default`）。
- `reset_theme`：一键恢复内置建筑级黑白基座（`default`）。

## 种子字段约定

- `id`：小写字母/数字/`_`/`-`，以字母或数字开头，长度 1–48；禁止使用保留值 `default`。
- `label`：简短中文或英文名称；禁止使用保留名（`default`、`默认`、`极简基座`、`高级白`、`高级黑`、`default light`、`default dark`）。
- `mode`：`"light"` 或 `"dark"`（默认 `"dark"`）。
- `seeds`（核心种子，均支持 `#RGB`、`#RRGGBB`、`#AARRGGBB`）：
  - `background`：主画布底色（`light` 宜高明度哑光，`dark` 宜深炭/墨黑，避免刺眼荧光色）
  - `foreground`：主文字颜色
  - `primary`：强调色（按钮、选中态、发送键、开关高亮）
  - `primaryForeground`：强调色上的前景色（可留空由对比度护栏自动推导）
  - `codeForeground`：行内与代码块主文字色（可留空自动推导）
- `overrides`（可选微调，也兼容直接写在 `seeds` 里）：
  - `card`、`sidebar`、`border`、`cardBorder`、`success`、`warning`、`error`
- `backgroundLayer`（可选背景质感层，克制优先）：
  - `kind`：`"solid"`（纯哑光，默认）/ `"subtle_gradient"`（柔渐变，不透明度上限 `0.35`）/ `"ambient_glow"`（单点环境微光，不透明度上限 `0.22`）
  - `secondaryColor`：副色（`subtle_gradient` 或 `ambient_glow` 使用）
  - `opacity`：强度比例

## 执行原则

1. 先理解用户的明暗倾向与氛围词，尽量给出克制的哑光建筑感配色（卡片与背景保持微弱明度差，避免高饱和渐变糊屏）。
2. 调用 `save_theme` 保存时，若用户明确要求「现在就换 / 应用 / 看看效果」，设置 `apply: true`；若只是「先存一个方案」，可设为 `false`。
3. 拿到工具返回后，简明告知用户主题名称、`id`、正文/强调色对比度；如果返回了非空的 `adjustments`，用一两句话说明护栏做了哪些自动修正。
4. 如用户要恢复默认外观，直接调用 `reset_theme`。
5. 若用户只是问有哪些主题，先调用 `list_themes` 再如实列出。
