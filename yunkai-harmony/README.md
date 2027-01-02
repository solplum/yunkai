# 云开鸿蒙版（yunkai-harmony）

HarmonyOS NEXT（API 26，ArkTS）本地优先手机 AI Agent：打开即对话，与 [yunkai-android](../yunkai-android) 共享核心 Agent 契约、忆枢协议向量、`HtmlGuard` 与内置技能配方。

## 核心能力

- **AgentLoop 与多协议流式引擎**：支持 OpenAI / Anthropic / Gemini 原生协议与 `MAIN` / `VISION` / `LIGHT` / `LONG` 角色路由、游标式 `SseStreamBuffer`、10/25/50 步数上限、必应/DeepSeek 双轨联网及端侧文档解析（txt/docx/xlsx/图片，暂不含 PDF）。
- **双轨四协议屏幕引擎**：`AVScreenCapture` 原生 NAPI 三态隐私闸门（`libyunkai_screen_privacy.so`）+ `CoreVisionKit` 离线 OCR 空间归并 + 免电脑本机无线 `NativeHdcDirectTransport`（亦可选 `CompanionHdcRelayTransport` + `scripts/hdc_relay.py`）+ `PageDiffVerifier` 动作前后差分闭环 + `YunkaiInputMethodAbility` 免剪贴板安全输入 + 轨迹蒸馏 SOP 技能复用。
- **生态与多屏探测**：运行时探测 `const.window.multi_screen_enable`（不支持多屏的零售机型诚实降级 Companion 或不可用），并接入实况窗降级通知、`WorkScheduler` 与 A2A `AgentExtension`。
- **忆枢记忆与安全存储**：RDB v4（8 张表）持久化 `core_blocks`、`archival`、`task_operations`（崩溃锁入 `UNKNOWN`）与 `action_receipts`；BM25 支持可复用倒排索引与跨实例失效；API 密钥经 HUKS 256 位 `AES-GCM`（`enc:v1:`）加密落盘。
- **技能、画布与主题系统**：内置 `eli5`、`狗头军师` 与 `theme` 三技能；HTML 画布经 `HtmlGuard` 净化后以 `data:base64` 加载（禁用 JS）；外观采用极简建筑感 `高级白` / `高级黑` 基座、`@theme` 自定义主题（WCAG AA 自动修复）与动效偏好控制。

## 构建、测试与测速

推荐使用统一验证脚本（需 DevEco Studio SDK 26、JBR、`hvigorw.js`、`ohpm` 与 `hdc`）：

```bash
python .agents/skills/verify/scripts/harmony_verify.py build
python .agents/skills/verify/scripts/harmony_verify.py test --suite all   # 126/126 ohosTest（2027-01-02 模拟器全绿）
node scripts/perf_bench.mjs                                               # 17 项 Node 核心测速
```

## 文档

- [AGENTS.md](AGENTS.md)：架构索引、开发硬约束与踩坑速查
- [.agents/skills/verify/SKILL.md](.agents/skills/verify/SKILL.md)：设备验证驱动说明
- [.agents/skills/verify/features/README.md](.agents/skills/verify/features/README.md)：按特性拆分的验收配方
