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

**云开是一个装在手机里的 AI 助手：它能直接看懂你的屏幕、按你的确认习惯操作应用、记住常用偏好，并把 API 密钥与记忆留在自己手机上。**

和普通聊天软件不同，云开没有中间代理服务器。文档解析在端侧完成，对话记录与长期记忆保存在设备里；问答所需内容、相关上下文及摘要请求直连你配置的模型端点。

---

## 效果演示

![云开演示](docs/screenshots/demo.gif)

完整 52 秒配音演示（屏幕理解、三档确认计划卡、敏感急停与本地隐私）：[观看 720p MP4 预览](docs/screenshots/demo-preview.mp4)

## 它能帮你做什么

| 日常场景 | 云开会怎么做 |
|---|---|
| 刷着别的应用想顺手提问 | 点开悬浮球呼出半屏对话，不用切出当前页面就能直接读屏问答（Android） |
| "帮我打开某个设置并改好" | 展示步骤计划卡并按你的确认档位执行，命中规则的步骤先暂停等你确认（Android） |
| 懒得每次重新交代背景 | 在本地记住你的偏好与常用信息，新对话自动关联，越用越顺手 |
| 手机里收到长文档看不完 | 丢给它 docx、xlsx、txt 或图片（Android 另支持文字型 PDF），本地解析后直接问答 |
| 想换种方式学新概念 | 导入自定义"@技能"说明书，或直接用内置的 `@eli5` 互动讲解画布 |

## 界面预览

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/android_chat.png" width="200" alt="Android 主对话与悬浮球"><br>
      <sub><b>Android 主对话</b><br>深色玻璃界面与悬浮球入口</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/android_screen_sense.png" width="200" alt="Android 屏幕感知与后台独立屏"><br>
      <sub><b>Android 屏幕感知</b><br>无障碍读屏、剪贴板护栏与独立屏</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/android_blacklist.png" width="200" alt="Android 屏蔽应用管理"><br>
      <sub><b>Android 隐私黑名单</b><br>屏蔽应用管理与视觉学习集</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/harmony_dark.png" width="200" alt="HarmonyOS 忆枢隐私与设置"><br>
      <sub><b>HarmonyOS 忆枢与设置</b><br>三挡记忆隐私与外观主题</sub>
    </td>
  </tr>
</table>

## 把手机交给 AI，怎么保证安全

云开按"平时少打扰，遇到风险和异常必停手"设计，把手机操作拆成四道直观护栏：

1. **先看懂再动手**：优先读取系统无障碍控件树，遇到没有标签的界面再结合端侧离线识字与视觉定位。每执行一步都会自动对比操作前后的屏幕变化，点空、跨应用弹出意外窗口或遇到防截屏保护页时会立即停下，不拿旧坐标乱点。
2. **计划卡追踪与三档确认随你选**：涉及点击和输入的任务会弹出步骤计划卡并按你的确认档位执行（命中闸门的步骤才暂停）。默认 **AI 自审**只在风险动作、敏感词、黑名单、遮挡或前台异常时暂停；**事事过问**会在所有文字输入前先问你；**完全访问**跳过确认提示（但遇到系统防截屏、黑名单或异常仍会自动停手）。
3. **敏感页面急停，卡死绝不盲目重放**：一旦识别到支付、转账、验证码、密码框或敏感输入内容，立即原地急停（**完全访问**除外）；内置常见银行与支付应用默认禁止读屏与截屏（可手动增补）。如果动作中途意外中断或前台应用被切走，状态机与本地操作账本会立即锁住进度，直到你亲眼核实手机页面后才解除限制，绝不把未确认的点击再点第二遍。
4. **密钥与记忆留在本地**：Android 端通过系统 `AndroidKeyStore` 加密保存你的 API 密钥；忆枢记忆与对话正文在落库前经过检索与隐私过滤，并提供**严格 / 标准 / 自由**三挡管控（严格档拦截并抹除规则匹配的密钥、身份证号与银行卡号；标准档放行密钥仅管控证件号与银行卡号；自由档不做拦截脱敏）。与模型对话、图片问答和摘要生成时，请求直连你自备的模型端点。

Android 端在 Android 14+ 设备上还支持通过 Shizuku 或无线 ADB 开启**后台独立屏**并行跑任务不抢前台，并能把符合条件的多步操作经验沉淀为脱敏 `@技能` 草稿（确认启用后即可复用）。

## 双端能力对比

| 能力 | Android (11+) | HarmonyOS NEXT (API 26) |
|---|:---:|:---:|
| 多步智能对话（流式输出、随时取消、必应/DeepSeek 双轨联网） | 支持 | 支持 |
| 多协议模型接入（OpenAI / Anthropic / Gemini，分角色配模型） | 支持 | OpenAI 兼容 |
| 看懂屏幕（无障碍读屏 + 离线识字 + 视觉定位 + 动作后核验） | 支持 | 未接入 ¹ |
| 安全动手操作（计划卡、三档确认、敏感急停、防误重放锁） | 支持 | 未接入 ¹ |
| 后台独立屏不抢前台（Android 14+，需 Shizuku 或无线 ADB） | 支持 | 不适用 ¹ |
| 隐私黑名单（内置常见银行与支付应用默认屏蔽，可手动增补） | 支持 | 未接入 ¹ |
| 悬浮球、半屏闪问面板与快捷设置磁贴 | 支持 | 不适用 ² |
| 忆枢本地记忆（本地触发摘要、BM25 检索、三挡隐私管控） | 支持 | 支持 |
| 技能与科普画布（`@技能`、自动路由、轨迹 SOP、HTML 讲解画布） | 支持 | 支持（无轨迹 SOP） |
| 端侧文档解析与问答（图片 / txt / docx / xlsx 零三方依赖） | 支持（含文字型 PDF） | 支持（暂不含 PDF） |

> ¹ 商用版 HarmonyOS NEXT 仅向应用市场上架审核通过的应用开放三方无障碍，且不提供三方截屏 API，因此鸿蒙端仅保留屏幕感知扩展骨架。
> ² HarmonyOS NEXT 不向普通应用开放全局悬浮球覆盖窗，鸿蒙端定位为打开即用的桌面助手。

## 快速上手

1. 安装或构建应用后，打开 **设置**，填入你的模型地址、API 密钥与模型名称即可开始本地对话。
2. Android 端如需看懂并操作屏幕，在 **设置 → 屏幕感知** 打开总开关，并按引导开启系统无障碍服务。
3. 如需在桌面其他应用上随时提问，保留 **悬浮球** 开启即可。

### 从源码构建

**Android**（`minSdk 30` / Android 11+，`targetSdk 36`）：

```bash
cd yunkai-android
./gradlew assembleDebug          # 生成 app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest      # 运行 JVM 单元测试
```

**HarmonyOS NEXT**（DevEco Studio / Hvigor，API 26）：

```bash
cd yunkai-harmony
hvigorw --mode module -p product=default assembleHap
```

<details>
<summary>技术实现与测试口径（开发者展开）</summary>

### 架构与核心模块

```mermaid
flowchart LR
    UI["UI 交互层\n主对话 / 悬浮球闪问 / 计划卡 / 设置"] --> VM["会话调度\nChatViewModel (Android)\nChat.ets (HarmonyOS)"]
    VM --> Loop["AgentLoop\n多步工具循环 / 工具结果隔离"]
    Loop --> Builtin["内置工具\n必应 / DeepSeek 搜索 / 端侧文档解析"]
    Loop --> Screen["屏幕感知与执行 (Android)\nA11y + 离线 OCR / VirtualDisplay / PostActionVerifier"]
    Loop --> Guard["安全状态机 (Android)\nWritePlanExecutor / SensitivePaused / OperationJournal"]
    Loop --> Memory["忆枢记忆\nBM25 检索 / 摘要 / PrivacyGate"]
    Loop --> Skill["技能与画布\n@技能 / 轨迹蒸馏 / 沙箱 WebView"]
    Loop --> LLM["模型客户端\nLlmClient + ModelAdapter (Android)\nLlmClient OpenAI 兼容 (HarmonyOS)"]
    Screen --> Store[("本地存储\nRoom + AndroidKeyStore AES-GCM\nRDB + Preferences")]
    Memory --> Store
```

- **屏幕核验与状态机**：写操作由 `propose_plan` 提交进 `WritePlanExecutor`，动作前后由 `PostActionVerifier` 与 `PageDiffEvaluator` 按动作类型核验打开应用、输入或控件/亮度网格差分；`FileOperationJournal` 在手势前通过 `fd.sync` 与原子替换落盘、核验后清除，若中断遗留未结算标记则在重启后锁入 `PlanState.Unknown`。
- **加密与隐私边界**：Android 端由 `SecretCipher` 通过 `AndroidKeyStore` 管理 256 位 `AES-GCM` 密钥；`PrivacyGate` 在双端采用同一套三挡规则（`strict` 拦截与脱敏 `secret`、`idnum`、Luhn 校验 `bankcard`；`standard` 放行 `secret`；`free` 全放行）。文档解析（`txt` / `docx` / `xlsx` 零三方依赖，Android 文字型 PDF 集成 `PdfBox-Android`）在端侧完成，问答请求将截断文本或压缩图片发往用户配置的模型端点；外部网页、搜索结果及 Android 文本/文档附件经 `UNTRUSTED_TOOL_PREFIX` 标记隔离提示词注入（图片附件与鸿蒙聊天直传附件按用户消息内容发送）。

### 测试与向量

- **单元测试**：Android 端声明 **340** 项 JVM `@Test` 用例；HarmonyOS 端源码声明 **90** 项测试用例（`ohosTest` 89 项含 `Logic.test.ets` 86 项，外加本地单测 1 项）。
- **双端测试向量**：Android 与 HarmonyOS 共享的 `bm25_cases.json`、`migrate_cases.json`、`privacy_cases.json` 测试向量文件逐字节一致，双端基于同一组用例校验检索与隐私拦截行为。
- **端到端验收**：支持基于模拟器与真机的 UI 全链路验收，覆盖读屏、`FLAG_SECURE` 人工接管、`OperationJournal` 崩溃恢复及多模型协议联调。

</details>

## License

[MIT](LICENSE)
