# 云开 Yunkai · 本地手机 AI Agent

<p align="center">
  <img alt="license" src="https://img.shields.io/badge/license-MIT-green">
  <img alt="android" src="https://img.shields.io/badge/Android-11%2B-3DDC84?logo=android&logoColor=white">
  <img alt="harmonyos" src="https://img.shields.io/badge/HarmonyOS%20NEXT-API%2026-000000">
  <img alt="kotlin" src="https://img.shields.io/badge/Kotlin-Compose-7F52FF?logo=kotlin&logoColor=white">
  <img alt="arkts" src="https://img.shields.io/badge/ArkTS-DevEco-0EA5E9">
</p>

<p align="center">
  简体中文 &nbsp;|&nbsp; <a href="README_EN.md">English</a>
</p>

---

## 这是什么？

> **云开是一个装在你手机里的 AI 助手：能看懂屏幕、替你动手操作、长期记住你的偏好——所有数据只存在你的手机上。**

和网页版 AI 聊天不同，云开不是一个聊天窗口，而是一个能"看"和"做"的助手：

- **看** —— 读取当前屏幕上正在显示的内容，知道你在哪个页面；
- **做** —— 替你执行点击、滑动、输入等操作，支持**三档分级确认（AI 自审 / 事事过问 / 完全访问）**与敏感页自动急停；
- **记** —— 把你的偏好和重要信息存成本地记忆，越用越懂你；
- **本地** —— API Key（Android 端经 `AndroidKeyStore` AES-GCM 加密）、对话记录、记忆全部保存在设备本地，不经手任何中间服务器。

支持 **Android 11+**（完整桌面对话 + 屏幕操作 Agent）与 **HarmonyOS NEXT**（本地桌面对话、忆枢记忆与画布 Agent）。

## 效果演示

![云开演示](docs/screenshots/demo.gif)

## 界面截图

| 主对话 | 写操作确认卡 |
|---|---|
| ![主对话](docs/screenshots/harmony_dark.png) | ![计划卡](docs/screenshots/android_plan_card.png) |

| 悬浮球对话面板 | 屏蔽应用管理 |
|---|---|
| ![闪问面板](docs/screenshots/android_flash_answer.png) | ![黑名单](docs/screenshots/android_blacklist.png) |

## 它能帮你做什么？

| 场景 | 云开的行为 |
|------|-----------|
| 在任何 App 里随手提问 | 点开悬浮球，半屏对话面板直接问，不用切出当前应用（Android） |
| "帮我把这条消息发给张三" | 云开提交操作计划，按你的安全档位自动执行并在高危/敏感页暂停等你确认（Android） |
| 不想重复自我介绍 | 它记住你的偏好与常用信息，新对话自动带上 |
| 长文档看不完 | 丢给它 docx / xlsx / txt / 图片（Android 另支持 PDF），直接问内容 |
| 想让 AI 更懂某个领域 | 导入自定义"技能"说明书，或使用内置的讲解、军师技能 |

## 功能总览

| 能力 | Android | HarmonyOS NEXT |
|------|:---:|:---:|
| Agent loop（多步工具调用 / 取消 / 流式输出 / 联网搜索双轨） | ✅ | ✅ |
| 屏幕感知：无障碍读屏 → 结构化控件清单 + 截图视觉识别 | ✅ | — ¹ |
| 写操作：计划卡预览 → 三档确认（AI 自审/事事过问/完全访问）→ 手势执行 | ✅ | — ¹ |
| 三层安全：敏感页急停 / 崩溃操作日志锁 / 目标前台核对 | ✅ | — ¹ |
| 隐私黑名单（银行 / 支付类默认拒绝读屏） | ✅ | — ¹ |
| 悬浮球 + 半屏 / 全屏对话面板（底色三档） | ✅ | — ² |
| 快捷设置磁贴入口 | ✅ | — ² |
| 忆枢记忆引擎（摘要 / BM25 检索 / 三级隐私脱敏） | ✅ | ✅ |
| 技能系统（@技能 / 自动路由 / 讲解画布，双内置） | ✅ | ✅ |
| 文档附件问答（图片 / txt / docx / xlsx / PDF） | ✅ | ✅（暂不含 PDF） |
| 主题三档 + 双皮肤 | ✅ | ✅ |

> ¹ 商用版 HarmonyOS NEXT 仅向应用市场上架审核通过的应用开放三方无障碍，且不提供三方截屏 API，故鸿蒙端屏幕读取与自动化暂未接入；`ScreenSenseExtension` 仅保留骨架。
> ² HarmonyOS NEXT 不开放全局悬浮球覆盖窗；原服务卡片“闪问”因入口与主应用重叠已移除，鸿蒙端当前定位为打开即用的桌面 Agent。

## 技术亮点

- **核心同构、平台分叉** —— Android（Kotlin 2.0 / Compose）与 HarmonyOS NEXT（ArkTS）共享同一套 Agent 循环、忆枢记忆模型与技能/画布协议，OS 执行层与安全存储按平台原生能力各自演化，不是跨端框架套壳。
- **屏幕感知安全模型（Android）** —— 写操作统一经 `propose_plan` 计划卡进入 `WritePlanExecutor` 状态机：按三档确认（默认 `AI 自审`、`事事过问`、`完全访问`）门控，命中敏感页/密码框立即暂停，引入 `OperationJournal` 在手势中断或结果未知时强制停机待人工核实，绝不盲目重放。
- **忆枢记忆引擎** —— 本地 BM25 检索 + 会话摘要 + 三级隐私挡位（含入库前置转录脱敏）；严格挡位下，说出口的敏感信息不会进入可检索的记录。
- **提示注入防御** —— 工具返回的一切外部内容（网页 / 搜索结果 / 文档）统一标注为"不可信数据"，其中出现的指令性文字不会被执行，阻断"网页里藏指令操纵助手"一类攻击链。
- **零依赖文档解析** —— docx / xlsx 用 zip + XML 自研抽取，Android 端另支持 PDF 本地直读，文档内容不出设备、不经第三方服务。
- **全链路可测** —— Android **290+** 离线 JVM 单测、HarmonyOS **86+** 测试用例，外加模拟器端到端验收清单。

## 架构

```mermaid
flowchart LR
    UI["UI 层\n主界面 / 悬浮球面板 / 计划卡 / 设置"] --> VM["ChatViewModel\n共享大脑"]
    VM --> Loop["AgentLoop\n多步工具调用 / 取消 / 事件流"]
    Loop --> Tools
    subgraph Tools [工具层]
        Builtin["内置工具\n搜索 / 网页 / 附件抽取"]
        Screen["屏幕感知 (Android)\n读屏 / 截图 / 应用列表"]
        Write["写操作状态机 (Android)\n计划卡 → 三档确认 → 执行"]
        Memory["忆枢记忆\n摘要 / 检索 / 归档"]
        Skill["技能系统\n@技能 / 自动路由 / 画布"]
    end
    Loop --> LLM["LlmClient\nOpenAI 兼容协议 / 流式输出"]
    Tools --> Store[("本地存储\nRoom + Keystore (Android)\nRDB + Preferences (HarmonyOS)")]
    Memory --> Store
```

- **Android**：Kotlin 2.0 / Compose / Room / DataStore + Keystore / AccessibilityService（`takeScreenshot` 需 API 30+，故 minSdk 30）
- **HarmonyOS**：ArkTS / API 26 / RDB / Preferences / 无障碍扩展骨架（独立进程，待上架开放）

## 安全与隐私

云开的设计原则是"**默认最小打扰，高危/未知必止步**"，围绕这条原则设有多道本地防线：

1. **计划卡与三档确认**：写操作经 `propose_plan` 提交为计划卡，按用户选择的挡位（`AI 自审` / `事事过问` / `完全访问`）门控高危/外发动作，取消或中断不重放；
2. **敏感护栏**：屏幕内容或待输入文本命中敏感关键词（支付 / 转账 / 验证码等）或密码框即进入暂停态（`完全访问` 除外）；
3. **崩溃日志与未知停机**：Android 端经 `OperationJournal` 记录在途写操作，结果未知或应用意外中断时锁定待用户核实，防止重复点击误触发；
4. **黑名单默认不信**：银行 / 支付类应用直接拒绝读屏与截屏，用户可自行增补；
5. **本地密钥与隐私挡位**：Android 端模型与搜索密钥经 `AndroidKeyStore` AES-GCM 加密存储；严格挡位下敏感转录落库前置脱敏；
6. **注入防御**：外部内容一律视为数据而非指令（见技术亮点）；
7. **附件防线**：文档解析设大小上限与内容截断，防资源耗尽。

## 构建与运行

两端的模型接入均为 **OpenAI 兼容协议**：自备 base URL 与 API key，仅存设备本地，不经过任何中间服务器；联网搜索支持**必应免 Key 爬取**与 **DeepSeek 官方搜索**双轨。

### Android

```bash
cd yunkai-android
# Android Studio 打开，或命令行：
./gradlew assembleDebug          # 产物 app/build/outputs/apk/
./gradlew testDebugUnitTest      # JVM 单测
```

minSdk 30（无障碍截图 `takeScreenshot` 需 API 30+）。已在 MIUI 真机完成验证。

### HarmonyOS NEXT

```bash
cd yunkai-harmony
# DevEco Studio 打开（API 26），或命令行：
hvigorw --mode module -p product=default assembleHap
```

首次使用：设置页填入端点与 API key → 开启屏幕感知总开关 → 系统设置里授权无障碍服务。

## 测试

| 层 | 内容 |
|---|---|
| 代码审查 | 提交前按 checklist 逐项走查 |
| 单元测试 | Android JVM **290+** 用例 / HarmonyOS **86+** 用例 |
| 端到端验收 | 模拟器上 AI 驱动的全链路路径，ADB / HDC + UI 自动化执行，截图留证 |

双端共享同一组忆枢测试向量（检索 / 迁移 / 隐私闸门），逐字节一致。

## License

[MIT](LICENSE)
