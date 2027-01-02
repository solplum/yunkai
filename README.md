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

**云开是一个装在手机里的 AI 助手：它能直接看懂你的屏幕、按规则安全操作应用、记住常用偏好，并把密钥、对话记录与记忆保存在自己手机上；模型推理、联网检索等外部请求直连你配置的端点与服务。**

和普通云端代聊应用不同，云开没有中间代理服务器。文档解析在端侧完成，API 密钥配置、对话记录与长期记忆留在设备本地；实际调用大模型时，API 密钥用于向所配置端点鉴权，问题、相关上下文/摘要及按需提取的文档正文或图片会直接发送至你配置的模型端点。

---

## 效果演示

![云开演示](docs/screenshots/demo.gif)

完整 52 秒配音演示（屏幕理解、三档确认计划卡、敏感急停与本地隐私）：[观看 720p MP4 预览](docs/screenshots/demo-preview.mp4)

## 它能帮你做什么

| 日常场景 | 云开会怎么做 |
|---|---|
| 刷着别的应用想顺手提问 | 点开悬浮球呼出半屏对话直接读屏问答（Android）；HarmonyOS 端定位为桌面助手并支持输入法顶栏唤起（`YunkaiInputMethodAbility`） |
| "帮我打开某个设置并改好" | 提交动作计划并按规则校验执行，按确认档位暂停确认，动作前后自动对比页面变化（HarmonyOS 端支持免电脑无线 HDC 直连，也可走 Companion HDC 中继） |
| 懒得每次重新交代背景 | 在本地记住你的偏好与常用信息，新对话按需关联，越用越顺手 |
| 手机里收到长文档看不完 | 在端侧解析 `docx`、`xlsx`、`txt` 或图片（Android 另支持文字型 PDF），再把所需内容发给你配置的模型问答 |
| 想换种方式学新概念或定制外观 | 导入自定义 `@技能` 说明书、使用内置 `@eli5` 互动讲解画布、通过 `@theme` 定制建筑感主题，或将成功操作轨迹蒸馏为待审核复用技能 |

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

云开按"平时少打扰，遇到风险和异常必停手"设计，明确区分本地存储、执行护栏与模型传输边界：

1. **先看懂再动手**：Android 优先读取无障碍控件树，HarmonyOS NEXT 走「控件树（已连接中继时）→ `CoreVisionKit` 离线 OCR 空间归并 → VLM 候选框二次复核」三级感知漏斗。每执行一步都会自动对比操作前后的页面差分（指纹 / 节点哈希 / 亮度网格），点空（`no_effect`）、意外弹窗或遇到系统隐私保护时立即中止旧坐标并重规划或人工接管。
2. **计划与确认规则随你选**：写操作经 `WritePlanExecutor` 校验后即开始执行（并非整份计划等待预先批准），按你在设置中选择的档位运行：默认 **AI 自审（`SMART`）**在敏感检查命中、模型标记 `confirm:true` 或敏感输入时暂停；**事事过问（`STRICT`）**保留敏感检查并暂停所有文字输入（非输入点击/滑动不逐条强制暂停）；**完全访问（`FULL_AUTO`）**跳过执行期分档确认与部分暂停提示（但独立的读屏黑名单、参数校验、步数上限及防重放锁仍会生效）。
3. **三态隐私闸门与崩溃不盲目重放**：HarmonyOS 端基于 `AVScreenCapture` 原生 NAPI 回调构建 `VERIFIED_PLAIN` / `KNOWN_SENSITIVE` / `UNKNOWN`（默认 fail-closed）三态隐私闸门，命中 `ENTER_PRIVATE_SCENE` / `CONTENT_HIDE` 立即触发人工接管，绝不把黑屏或隐私页送给模型；云开输入法按 `inputPattern` 与 `editorEpoch` 拒绝密码/OTP 框写入。双端均在动作前将操作写入本地账本，若中途强杀或崩溃，重启后未结算操作自动锁入 `UNKNOWN`，绝不自动重放。
4. **密钥与记忆留在本地**：Android 通过 `AndroidKeyStore`、HarmonyOS 通过 HUKS（`@kit.UniversalKeystoreKit`）以 256 位 `AES-GCM` 加密保存你的 API 密钥（HarmonyOS 落盘为 `enc:v1:` 并自动迁移旧明文）；忆枢记忆与对话正文受 **严格 / 标准 / 自由** 三挡隐私拦截。同时需明确：与模型对话、图片问答、摘要及检索功能会把相应上下文发往你自备的模型端点或必应/DeepSeek 服务，**本地优先不等于完全离线**。

后台执行隔离方面：Android 14+ 支持 Shizuku / 无线 ADB `VirtualDisplay`；HarmonyOS NEXT 通过 `DisplayCapabilityProbe` 在运行时探测 `const.window.multi_screen_enable`，支持多屏能力时可创建受隐私闸门守护的虚拟屏（靶应用已在主屏前台时拒绝劫持），不支持的零售机型（如已实测的 HUAWEI Pura 70）则诚实降级到第二设备 Companion 执行或提示不可用，绝不假装后台独立屏。

## 双端能力对比

| 能力 | Android (11+) | HarmonyOS NEXT (API 26) |
|---|:---:|:---:|
| 多步智能对话（流式输出、随时取消、必应/DeepSeek 双轨联网） | 支持 | 支持 |
| 多协议模型接入（OpenAI / Anthropic / Gemini，`MAIN`/`VISION`/`LIGHT`/`LONG`） | 支持 | 支持 |
| 看懂屏幕（分级读屏 + 离线 OCR + 视觉复核 + 动作后页面差分） | 支持 | 支持 ¹ |
| 安全动手操作（计划校验、三态隐私闸门、三态回执、`UNKNOWN` 崩溃锁） | 支持 | 支持（原生无线直连 / 可选 Companion 中继）¹ |
| 免剪贴板安全输入（密码/OTP 拒写、防切窗误写保护） | 支持 | 支持（可选 `云开输入法` 扩展）² |
| 后台隔离屏（不抢前台、主屏占用拒劫持、隐私事件即时回收） | 支持（Android 14+） | 按 `multi_screen` 探测 / Companion 降级 ¹ |
| 隐私黑名单与原生隐私保护（银联/支付屏蔽、系统隐私页人工接管） | 支持 | 支持（规则黑名单 + `AVScreenCapture` NAPI 闸门） |
| 悬浮球、半屏闪问面板与快捷设置磁贴 | 支持 | 不适用（改用应用内桌面 + 输入法顶栏）² |
| 忆枢本地记忆（本地触发摘要、BM25 检索、三挡隐私管控） | 支持 | 支持 |
| 技能、主题与画布（`@技能`、自动路由、轨迹蒸馏 SOP、`@theme` 定制主题、HTML 画布） | 支持 | 支持 |
| 鸿蒙生态能力（实况窗降级通知、`WorkScheduler`、A2A `AgentExtension`） | 不适用 | 骨架接入并已通过单元/注册验收 |
| 端侧文档解析与问答（图片 / txt / docx / xlsx 零三方依赖） | 支持（含文字型 PDF） | 支持（暂不含 PDF） |

> ¹ 商用零售版 HarmonyOS NEXT 不向普通侧载应用开放三方 `AccessibilityExtensionAbility` 与系统级静默截屏/注入权限，因此鸿蒙端通过「`AVScreenCapture` + `CoreVisionKit` + `NativeHdcDirectTransport`（本机无线调试直连，免电脑；亦可选 `Companion HDC Relay` `hdc rport` 中继）+ `@ohos.UiTest`」双轨四协议实现跨应用感知与执行闭环。
> ² HarmonyOS NEXT 不向普通应用开放全局悬浮球覆盖窗，鸿蒙端提供可选系统输入法扩展 `YunkaiInputMethodAbility`（键盘顶栏呼出 + `InputClient.insertText` 免剪贴板中文/Emoji/多行输入）。

## 快速上手

1. 安装或构建应用后，打开 **设置**，选择接口协议（自动 / OpenAI / Anthropic / Gemini），填入你的模型地址、API 密钥与按角色分配的模型名称即可开始对话。
2. Android 端如需看懂并操作屏幕，在 **设置 → 屏幕感知** 打开总开关，并按引导开启系统无障碍服务。
3. HarmonyOS 端如需使用免剪贴板中文注入或跨应用执行：可在系统输入法设置中启用 **云开输入法**；跨应用控制可在 **设置** 中填入本机无线调试端口使用免电脑直连（`NativeHdcDirectTransport`），也可在桌面/伴随端运行 `yunkai-harmony/scripts/hdc_relay.py` 并通过 `hdc rport` 连接。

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
    UI["UI 交互层\n主对话 / 设置 / 技能库 / 云开输入法"] --> VM["会话调度\nChatViewModel (Android)\nChat.ets (HarmonyOS)"]
    VM --> Loop["AgentLoop\n多步工具循环 / 非信任工具隔离"]
    Loop --> Builtin["内置工具\n必应 / DeepSeek 搜索 / 端侧文档解析"]
    Loop --> Screen["屏幕感知与执行（双轨四协议）\nA11y 或 AVScreenCapture+OCR / HDC Driver / PageDiff"]
    Loop --> Guard["安全状态机与持久化\nWritePlanExecutor / PrivacyGate / RDB v4 + TaskOperationRepo"]
    Loop --> Display["后台隔离容器\nVirtualDisplay 或 Companion 降级"]
    Loop --> Memory["忆枢记忆\nBM25 检索 / 摘要 / PrivacyGate"]
    Loop --> Skill["技能与画布\n@技能 / 轨迹蒸馏 SOP / 沙箱 WebView"]
    Loop --> LLM["多协议模型客户端\nOpenAI / Anthropic / Gemini（MAIN/VISION/LIGHT/LONG）"]
    Screen --> Store[("本地加密存储\nRoom v9 + AndroidKeyStore AES-GCM\nRDB v4 + Preferences + HUKS AES-GCM")]
    Memory --> Store
```

- **双轨四协议与状态机**：抽象 `BusinessAction`、`ScreenDriver`、`TextInjector`、`DisplayContainer` 四组核心协议。写操作经 `WritePlanExecutor` 与 `BusinessActionRouter` 生成三态回执（`ACCEPTED` / `LANDED` / `COMPLETED`），动作前后由 `PageDiffVerifier`（页面指纹 / 节点摘要哈希 / `FrameLumaGrid`）校验差分，`TaskOperationRepo` 在执行前落盘并于崩溃/强杀重启后锁定 `UNKNOWN` 拒绝盲目重放；成功轨迹经 `TrajectoryRecorder` → `TrajectoryDistiller` 脱敏生成 `Pending` 技能并由 `DeterministicReplayer` 优先复用。
- **加密、隐私与请求边界**：Android `SecretCipher` 使用 `AndroidKeyStore`，HarmonyOS `SecretCipher` 使用 HUKS（`@kit.UniversalKeystoreKit`）管理 256 位 `AES-GCM` 密钥并将配置凭证加密为 `enc:v1:`；`PrivacyGate` 在双端执行同一套 `strict` / `standard` / `free` 脱敏矩阵。文档解析在端侧运行后按需发送截断文本/图片至配置模型端点，网页与文档正文统一注入 `UNTRUSTED_TOOL_PREFIX` 非信任隔离提示。

### 测试与向量

- **单元测试与测速**：Android 端 `47` 套、**371** 项 JVM `@Test` 用例（含 `CoreRegressionTest`、`ThemeSystemTest`、`ThemeToolsContractTest`、`DbMigrationChainTest` 及 `YUNKAI_BENCH=1` 触发的 `CorePerfBenchmark` 17 项冻结基准）；HarmonyOS 端 **126** 项 `ohosTest` Hypium 用例（含 `Ability.test.ets`、`Logic.test.ets`、`ThemeMode.test.ets`、`PhaseH1.test.ets`..`PhaseH4.test.ets`、`ThemeSystem.test.ets`，已在 DevEco 模拟器全量实测通过 `126/126`），另附 Node 核心测速 `node yunkai-harmony/scripts/perf_bench.mjs`（17 项）。
- **双端测试向量**：Android 与 HarmonyOS 共享的 `bm25_cases.json`、`migrate_cases.json`、`privacy_cases.json` 测试向量文件逐字节一致，双端基于同一组用例校验检索与隐私拦截行为。
- **端到端验收**：支持基于模拟器与真机的全链路脚本验收（`yunkai-harmony/.agents/skills/verify/scripts/harmony_verify.py`），覆盖 HUKS 密文落盘、离线 OCR、隐私闸门、Companion HDC Relay 多屏探测、输入法注册表及生态扩展声明。

</details>

## License

[MIT](LICENSE)
