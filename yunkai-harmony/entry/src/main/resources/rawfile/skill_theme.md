---
name: theme
description: 定制、保存、预览、切换或重置应用外观主题（仅调整色板、对比度与克制背景层，自动满足 WCAG 可读性护栏）。用户提到换主题、定制配色、护眼模式、莫兰迪、赛博、极简配色或 @theme 时使用。
---

# @theme 主题定制指南

你可以通过以下 5 个原生工具实时管理和切换云开的外观主题，所有修改会立即写入本地配置并热刷新界面：

- `list_themes`：查看内置「极简基座（高级白 / 高级黑）」、当前激活主题与全部已保存的自定义主题。
- `save_theme`：校验、自动修复 WCAG 对比度并保存自定义主题。支持传入扁平种子字段（`id`、`label`、`primary`、`background`、`surface`、`text`、`mutedText`、`border`、`ok`、`warn`、`error`、`codeBg`、`codeText`、`inlineCodeText`、`backgroundLayer`）或完整的 `theme_json`（兼容 JSONC 注释与尾逗号）。默认 `apply: false`，当用户要求「立即应用/换上」时显式传入 `apply: true`。
- `apply_theme`：按 `id` 切换到指定已保存主题（传 `default` 回到内置极简基座）。
- `delete_theme`：按 `id` 删除已保存的自定义主题；若删掉的是当前激活主题，自动回退到 `default`。
- `reset_theme`：立即恢复内置「极简基座（高级白 / 高级黑）」。

## 设计原则

1. **先查后改**：在覆盖同名主题或切换前，可先调用 `list_themes` 了解现有列表。
2. **命名克制**：`id` 使用小写英文字母、数字、连字符或下划线（如 `forest-ink`、`slate-paper`、`nordic-mist`），禁止使用保留名 `default`；`label` 使用简洁中文或英文（禁止「默认」「极简基座」「高级白」「高级黑」等保留名）。
3. **建筑感配色**：优先使用低饱和、柔和耐看的纸面色与墨色作为背景和卡片，仅用一个清晰的主色 `primary` 点亮核心按钮和强调态。避免刺眼纯荧光大面积铺底。
4. **对比度自动护栏**：工具内部会自动计算 WCAG 2.1 亮度与对比度，若种子色在浅/深模式下过暗、过亮或可读性不足，会自动微调并在返回结果 `repairs` 数组中如实告知用户。
5. **克制背景层**：可选 `backgroundLayer` 仅支持 `none`、`subtle_gradient`（opacity ≤ 0.35）或 `ambient_glow`（opacity ≤ 0.22），绝不使用喧宾夺主的大图或高频率闪烁动画。
6. **简洁汇报**：工具执行完成后，用 2–4 行简明说明主题名称、主色/纸面基调以及是否触发了对比度自动修复。
