# yunkai-harmony（云开鸿蒙版）— Agent 规则

## 定位
HarmonyOS NEXT（API 26，ArkTS）本地优先手机 AI Agent：打开即对话，多步工具调用，`@技能名` 强制注入或自动路由，回答为聊天气泡或整页 HTML 画布。位于 `project/yunkai/yunkai-harmony`（远端 `https://github.com/solplum/yunkai`，兄弟工程 `../yunkai-android`）。与 Android 共享核心 Agent 契约、忆枢协议向量、`HtmlGuard` 及内置技能配方（`eli5` / `狗头军师` / `theme`），改动内置配方须双端同步。

## 构建、测试与测速
- **统一验证工具（首选）**：`python .agents/skills/verify/scripts/harmony_verify.py`
  - `build`：构建双签名 HAP（`entry-default-signed.hap` 与 `entry-ohosTest-signed.hap`）
  - `test --suite all`：运行全部 `ohosTest` Hypium 套件（`ActsAbilityTest`、`logicTest`、`themeModeTest`、`phaseH1Test`..`phaseH4Test`、`themeSystemTest`，最新 `126/126 PASS`）
  - 其余子命令：`targets` / `emulator-start` / `install` / `wake` / `launch` / `doctor` / `inspect` / `dump` / `shot` / `tap` / `long-press` / `fill` / `key` / `swipe` / `expect` / `cleanup`；验收配方见 `.agents/skills/verify/features/README.md`。
- **Node 冻结基准**：`node scripts/perf_bench.mjs`（17 项核心引擎测速）。
- **CLI 构建**：`DEVECO_SDK_HOME='D:\Huawei\DevEcoStudio\sdk' node "D:/Huawei/DevEcoStudio/tools/hvigor/bin/hvigorw.js" --no-daemon --mode module -p product=default assembleHap`（测试包加 `-p module=entry@ohosTest`；签名构建需 `PATH` 前缀 DevEco JBR）。
- **双包铁律**：主代码或 `rawfile` 改动后必须同时重编并安装 `default` 与 `ohosTest` 两个 HAP；模拟器息屏时 `aa test` 报 `10106102`，先唤醒解锁（`harmony_verify.py test` 已自动处理）。
- **设备约定**：模拟器默认 `127.0.0.1:5555`（以 `targets` 输出为准），真机 `2MH0224513029186`；`hdc` 调用在 Git Bash 下加 `MSYS_NO_PATHCONV=1`；收尾保持 `hdc fport ls` 为 `[Empty]` 且无残留 `hdc_relay.py`。

## 技术栈与目录
ArkTS（API 26）+ ArkWeb + RDB v4。入口 `entry/src/main/ets/`：
- `pages/`（`Index`、`Chat`、`Settings`、`SkillManage`、`MemoryManage`、`Canvas`、`YunkaiKeyboard` 及 `pages/components/`）
- `service/`（`AgentLoop`、`LlmClient`、`SearchClient`、`HtmlGuard`、`HtmlExtractor`、`DocTextExtractor`、`SkillImporter`、`tools/{AgentTool,ScreenTools,ThemeTools}`）
- `service/llm/`（`ModelAdapter`、`OpenAiAdapter`、`AnthropicAdapter`、`GeminiAdapter` 及协议封装）
- `service/hdc/`（`HdcTransport`、`HdcDirectClient`、`HdcProtocol`、`HdcFrameReader`、`HdcDirectKeyStore`、`HdcTargetParsers`、`NativeHdcDirectTransport`、`CompanionHdcRelayTransport`）及 `scripts/hdc_relay.py`
- `service/screen/`（`PrivacyScreenGate`、`AvScreenCaptureService`、`FrameLumaGrid`、`OcrSpatialMerger`、`OfflineOcrService`、`PerceptionFunnel`、`UiTestScreenDriver`、`PageDiffVerifier`、`WritePlanExecutor`、`ScreenLogic`、`VisualGrounding`）+ `entry/src/main/cpp/avscreen_privacy_napi.cpp`
- `service/skill/`（`TrajectoryRecorder`、`TrajectoryDistiller`、`DeterministicReplayer`）
- `service/display/`（`DisplayCapabilityProbe`、`VirtualDisplayContainer`、`CompanionDisplayContainer`、`DisplayContainerRouter`）与 `service/ecosystem/`（`LiveViewService`、`YunkaiWorkScheduler`、`BackgroundScheduleService`、`A2AProviderAdapter`、`A2AServerLoader`、`YunkaiAgentExtension`）
- `ime/`（`ImeBridge`、`ImeTextInjector`、`YunkaiInputMethodAbility`）
- `memory/`（`Bm25`、`MemoryStore` 跨实例版本失效、`PrivacyGate`、`Summarizer`、`Migrator`、`MemoryInjection`）
- `store/`（`Db` RDB v4 共 8 张表、`ConversationRepo`、`MessageRepo`、`SkillRepo`、`TaskOperationRepo`、`ActionReceiptRepo`、`ConfigStore`、`SecretCipher` HUKS AES-GCM `enc:v1:`）
- `theme/`（`Schemes`、`ThemeColorMath`、`ThemeSpec`、`ThemeTokens`）与 `common/`（`ThemeMode`、`WallpaperLayer`、`MarkdownLite`）
- 内置技能 `entry/src/main/resources/rawfile/{skill_eli5,skill_goutoujunshi,skill_theme}.md`；单测 `entry/src/ohosTest/ets/test/{Ability,Logic,ThemeMode,PhaseH1,PhaseH2,PhaseH3,PhaseH4,ThemeSystem}.test.ets`。

## 硬约束
- **平台禁区**：商用零售版 HarmonyOS NEXT 不开放未上架三方 `AccessibilityExtensionAbility`（`ScreenSenseExtension` 仅作历史保留）；不申请 `ACCESS_VIRTUAL_SCREEN` / `CAPTURE_SCREEN` / `INJECT_INPUT_EVENTS`；勿用 `aa start -d <displayId>`；不用 CLI `uitest uiInput` 做多屏分流或中文输入；`build-profile.json5` 的 `compatibleSdkVersion: "6.1.1(24)"` 不可上调至 `26.0.0`，否则 API 24 零售机无法安装。
- **`A2AServerLoader` 静态导入**：`ets-loader` 仅重写静态 `import ... from '@kit.AgentFrameworkKit'`；加载前须校验 `canIUse('SystemCapability.AI.Agent.AgentKit')` + `deviceInfo.sdkApiVersion >= 26` + 非模拟器，避免缺失 `agentKitHsp` 触发 `SIGABRT`。
- **子进程隔离**：`YunkaiWorkScheduler`（`:workScheduler`）仅准调用 `TaskOperationRepo.listUnknown` 只读巡检，严禁调用 `ensureRecovered` 覆盖主进程健康在途记录。
- **主题与生命周期防崩**：皮肤与主题只走 `applySkinAndTheme` 单点；`setColorMode` 须在窗口创建及 `loadContent` 之后应用，且禁止在 `onConfigurationUpdate` 内再次调用 `setColorMode`（会无限递归 `RangeError`）；ArkTS 模块常量须声明在引用它的类之前，避免 TDZ `ReferenceError`。
- **WebView 与网络口径**：HTML 画布一律 `data:base64` 加载且 `javaScriptAccess(false)`；`List` 内嵌卡禁用 `controller.loadData`；`max_tokens=16384`，`LlmClient` `readTimeout >= 600s`；流式解析须识别部分端点在令牌失效时返回 HTTP 200 + JSON 错误体。
- **安全与崩溃锁**：API key 与中继 token 仅存本地 Preferences（HUKS `enc:v1:`），永不进仓库/报告/记忆；转录入库前置 `PrivacyGate.redact`；`AgentLoop` 工具失败一律回传 `{"error":...}` JSON；崩溃重启挂起操作锁入 `UNKNOWN` 禁止自动重放。
- **搜索与签名排障**：必应搜索词经 `SearchClient.extractKeywords`；改图标须 `bm uninstall` 刷缓存；`9568332`=卸载重装、`9568423`=重勾自动签名。

## 当前状态（2027-01-02，main @ `2dd7480`）
- 已合入 Phase H1–H4 双轨四协议、免电脑原生无线 HDC 直连（`NativeHdcDirectTransport` / `HdcDirectClient`）、HDC 协议拆分与 `dumpLayout`/`screenCap` 单往返合并、BM25/隐私/HTML/SSE/屏幕热路径极限优化与并发安全加固（PR #2、`eb93532`）、建筑感极简黑白与 `@theme` 主题系统（PR #3、`2dd7480`）。
- 最新联合体检：双签名 HAP 构建通过，Node 基准 `17/17` `errors=0`，`eli5_emulator` `aa test --suite all` `126/126 PASS`（`Failure: 0, Error: 0`）。
- 待真机终验：HUAWEI Pura 70（`2MH0224513029186`）在线解锁后补测合并后 `dumpLayout`/`screenCap` 真实 `hdcd` RTT 与无线直连闭环；历史细节见 `git log`。
