# 云开（Yunkai）全仓深读与对标 Mika（`wangzan101/Mika`）全景评估与演进方案

> [!NOTE]
> 本文档第一至三节保留早期 Phase 0 对标 Mika（`wangzan101/Mika`）的历史基线快照。截至 `2027-01-02`（`main` @ `2dd7480`），Android Phase 0–2、HarmonyOS Phase H1–H4 与免电脑原生无线 HDC 直连、双端核心引擎物理极限优化（PR #2）以及建筑感极简黑白与 `@theme` 主题系统（PR #3）均已合入 `main`；当前联合体检为 Android `371/371`、HarmonyOS 模拟器 `126/126`，现役架构口径请以根目录 [AGENTS.md](../AGENTS.md) 与双端 `AGENTS.md` / `README.md` 为准。

---

## 一、云开（Yunkai）真实家底全景盘点

### 1.1 架构全貌与模块地图

云开由同一 Git 仓库下的双子工程构成：[yunkai-android/README.md](../yunkai-android/README.md)（`78` 个 Kotlin 主源文件含 `SecretCipher.kt`，Room v7，`290` 项离线 JVM 单测）与 [yunkai-harmony/AGENTS.md](../yunkai-harmony/AGENTS.md)（`43` 个 `.ets` 主源文件，RDB v3，`86` 个 `Logic.test.ets` 用例 + `3` 个其他用例）。

```mermaid
flowchart LR
    subgraph Yunkai["云开 Yunkai (Phase 0 基线实态)"]
        direction TB
        YUI["UI 宿主 (MainActivity / FlashActivity 悬浮面板)"] --> YVM["ChatViewModel 共享大脑"]
        YVM --> YLoop["AgentLoop (OpenAI /chat/completions 单协议 + SSE 30s 看门狗)"]
        YLoop --> YYishu["忆枢记忆 (Room v7 Core/Archival BM25 + 三档隐私脱敏)"]
        YLoop --> YSkill["静态技能 + HTML 画布 (WebView data:base64 禁用 JS)"]
        YLoop --> YScreen["屏幕感知与写操作 (仅 Android 接线)"]
        YScreen --> YDisplay["物理主屏 DEFAULT_DISPLAY (A11y 读屏/截屏 + 三档即时计划卡)"]
        YHarmony["HarmonyOS 端 (共享内核/忆枢; 屏幕扩展仅空骨架, 真机无障碍被系统拦截)"]
    end

    subgraph Mika["Mika wangzan101/Mika (对标标杆)"]
        direction TB
        MUI["UI / PlansScreen / Teach 悬浮录制"] --> MLoop["AgentLoop (:core 纯 JVM 模块)"]
        MLoop --> MLLM["4 原生协议 (OpenAI / Responses / Anthropic / Gemini + Keystore)"]
        MLoop --> MMem["加密记忆 + 4 条自进化链路 (SkillDrafter / AppKnowledge / Replayer / Teach)"]
        MLoop --> MTrig["AlarmManager 定时/条件触发 + 通知摘要"]
        MLoop --> MScreen["ShellService UID-2000 + A11y + 本地 ML Kit OCR + 红框二次确认"]
        MScreen --> MDisplay["后台隔离 VirtualDisplay (API 34+ 独立焦点, 最多 3 路并行)"]
    end
```

### 1.2 三态演进脉络与真实边界

| 维度 | ① 早期基线 | ② Phase 0 已收口基线 | ③ 仍待 Phase 1 / Phase 2 攻克边界 |
|---|---|---|---|
| **屏幕执行与可靠性** | 悬浮球（`TYPE_ACCESSIBILITY_OVERLAY` + 底缘云散消失）与 [AndroidManifest.xml](../yunkai-android/app/src/main/AndroidManifest.xml#L29-L34) 宿主 `FlashActivity` 共享大脑；[WritePlanExecutor.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/WritePlanExecutor.kt#L32-L40) 支持 `FULL_AUTO`/`SMART`/`STRICT` 三档。 | 落地 [ActionOutcome.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/ActionOutcome.kt)、[OperationJournal.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/OperationJournal.kt)、[TargetForeground.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/TargetForeground.kt)、[VisualGrounding.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/VisualGrounding.kt) 及其单测；修补 `waitForTarget` 回正、`evaluateSensitiveAction` 遮挡防护与 `PlanCard` 状态保留。 | Phase 0 仅过离线 JVM `290` 项单测与 `assembleDebug`，**尚未在模拟器与真机完成端到端实跑**；且仍运行在物理主屏，无动作后页面差分校验。 |
| **自绘输入框与视觉坐标** | 曾有 `ACTION_PASTE` 与长按粘贴兜底；旧版 `extractElements` 坐标中心偏移 bug。 | 移除不安全粘贴兜底，保留 `ACTION_SET_TEXT` + 严格 `==` 回读；`VisualGrounding.extractElements` 修复缩放比例换算并收敛不可解析 JSON。 | 无法通过无障碍写入的自绘/WebView 输入框目前停机提示手输；仍依赖 VLM 识别界面，**无端侧离线 OCR**。 |
| **搜索引擎轨** | `bing` 免 Key 爬取 + `bocha`/`tavily`。 | 双端下线 Bocha/Tavily，迁移为 `bing \| deepseek` 双轨（[Types.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/model/Types.kt#L145)）。 | 鸿蒙端因无本地 `hvigor` 环境尚未重跑动态全流程，已在 [manifest.yaml](../yunkai-harmony/tests/fullflow/manifest.yaml) 对齐端口与用例计数。 |
| **双端解耦与文档校真** | 曾要求全栈双端逐字节同步，根 `README.md` 曾误标双端全绿与“每步批准”。 | [README.md](../README.md)、[README_EN.md](../README_EN.md)、[yunkai-android/AGENTS.md](../yunkai-android/AGENTS.md) 已修正：明确仅共享核心协议与忆枢向量，鸿蒙端因系统阻塞三方无障碍/截屏/悬浮窗转入低频维护。 | Android 端已解除禁库与同步枷锁，可独立引入 `AndroidKeyStore`、离线 OCR、多协议与后台独立屏。 |

---

## 二、云开 vs Mika（`wangzan101/Mika`）七维深度对标矩阵

> [!IMPORTANT]
> 云开侧描述核验自本仓库源码与 `AGENTS.md`；Mika（`wangzan101/Mika`，Apache-2.0，`v0.1.45` / Gradle `0.1.46`，`minSdk=29` / `targetSdk=35`）信息综合自公开源码架构、文档与 PR 调研。

| 对标维度 | 云开（Yunkai · Android Phase 0 实态） | Mika（`wangzan101/Mika`） | 核心差距与工程权衡 |
|---|---|---|---|
| **1. 执行容器与权限底座** | 仅 `AccessibilityService`（`minSdk=30`），操作与截图均在物理主屏 `Display.DEFAULT_DISPLAY`（[ScreenSenseService.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/ScreenSenseService.kt#L135-L136)）。`OpenApp` 与 `bringToForeground` 会抢占前台，暂停后等用户 `60s` 内手动切回。 | 无线 ADB（或 USB / root）拉起 UID-2000 `ShellService`（Shizuku PR `#705` 未合入主干）。按 API 分代建隐藏 `VirtualDisplay`（API 31-32 `ImageReader`、API 33 `TRUSTED`、API 34+ `OWN_FOCUS` 支持并行 3 路）；`AppMuter` 静音，`MainScreenWatch` 拉回溢出。 | **并发体验 vs 上手门槛**：云开免配对零门槛但霸占主屏；Mika 后台双屏互不干扰但无线配对步骤繁琐、易受断 Wi-Fi 与国产 ROM 影响。 |
| **2. 屏幕感知与视觉定位** | 无障碍 `read_screen`（600 节点 / 深度 24 DFS）；`10` 个 `VISION_DEFAULT` 应用 + `<5` 节点自动学习走 `takeScreenshot` + VLM JSON 坐标（[ScreenLogic.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/ScreenLogic.kt#L41-L60)、[VisualGrounding.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/VisualGrounding.kt)）。**无本地 OCR**；微信/QQ 硬禁写操作。 | 无障碍（`@eN` 稳定引用与增量 diff）+ **端侧离线 Google ML Kit OCR `16.0.1`**（中英并行并空间归并到可点击控件）+ 自适应 VLM 兜底 + `Locator` **红框二次确认**（Yes/No 复核）。 | **Token 与精度差距**：云开遇自绘页或面板遮蔽即打一次完整 VLM，且无红框复核与文字空间匹配；补离线 OCR 可省 70%+ 慢且贵的 VLM 调用。 |
| **3. 动作空间、闭环自愈与输入注入** | `6+1` 原语，单轮最多 `3` 计划（[PlanTool.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/PlanTool.kt#L24-L35)）。`Input` 依赖焦点 `ACTION_SET_TEXT` + 严格 `==` 回读；`plan_done` 标 `"result_verified": false`。 | 30+ 细粒度工具（含 `do_steps` 断言批处理、`phone_set_wheel`、`press_key`）；输入三段走（`DISPLAY_IME_POLICY_LOCAL`、`injectAsciiText`、保留剪贴板恢复的 `typeUnseen` + OCR 校验）；每步前后 `InterfaceDiff` + `FrameDiff` 差分闭环 + `GuardRules`。 | **闭环校验与非标输入**：云开的 `OperationJournal` + `ActionOutcome` 防盲目重放非常严谨，但缺少动作后页面变化自动判定与自绘/WebView 输入能力。 |
| **4. 安全与隐私护栏** | 8 大银行黑名单 + 空包名/TOCTOU `fail-closed`；7 敏感词 + `isPassword`；[PrivacyGate.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/memory/PrivacyGate.kt) 转录前置脱敏；`<untrusted>` + [HtmlGuard.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/HtmlGuard.kt)；`OperationJournal` 崩溃未知锁；**Phase 0 已补 [SecretCipher.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/store/SecretCipher.kt) `AndroidKeyStore` 加密**。 | `KeystoreKeyCipher` AES-GCM 全量加密；`<untrusted>`；`Ask` 仅拦带金额的支付动作；`FLAG_SECURE` 连续黑帧触发 `CAPTURE_UNAVAILABLE` 并切主屏人工 `Takeover`。 | 云开三档分级与黑名单更保守稳健，**尚缺显式 `FLAG_SECURE` 黑屏识别与接管流程**。 |
| **5. 记忆与技能演进** | **忆枢（Yishu）**：Room v7 `core`（`human` 800 / `persona` 600）+ BM25 `archival` + `Summarizer`。技能为静态 Markdown（`@技能` / `use_skill`）+ **HTML 互动讲解画布**。无轨迹录制/蒸馏。 | 加密 `MemoryStore` + `TaskMemory` + **四条自进化管线**：`SkillDrafter`（`Pending→Trial→Active`）、`AppKnowledgeLearning`、零 LLM `Replayer`、`Teach Mika` 悬浮录制。 | **静态知识库 vs 自进化复利**：云开隐私脱敏与知识画布更强，缺乏轨迹蒸馏 SOP 与零大模型复放。 |
| **6. 主动性与后台任务** | **无**：无 `WorkManager` / `AlarmManager` / 通知监听触发。 | `AlarmManager` 定时/条件只读探测+执行、`NotificationListenerService` 摘要。 | 排在 Phase 2 后台执行容器稳定之后演进更稳妥。 |
| **7. 模型协议与工程底座** | OpenAI `/chat/completions` 单协议（[LlmClient.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/LlmClient.kt)）；仅智谱端点切 `longModel`。 | 原生适配 **4 大协议**（OpenAI `/chat/completions`、`/responses`、Anthropic `/v1/messages`、Gemini `:generateContent`）及 `Main`/`Vision`/`Light` 等多角色分流。 | 需在 Phase 2 抽象 `ModelAdapter` 与通用角色路由。 |

---

## 三、云开的差异化护城河（Mika 不具备或弱于云开的长板）

1. **带分级隐私脱敏的“忆枢（Yishu）”记忆工程**：入库前置转录脱敏（`strict` / `standard` / `free`）+ 协议化评测。
2. **结构化 Prompt 注入与 HTML 沙箱防御**：`UNTRUSTED_TOOL_PREFIX` + `HtmlGuard` + 禁 JS `WebViewPool`。
3. **免电脑、零配置的轻量悬浮交互**：悬浮球 + 可拖拽半屏/全屏共享大脑面板 + 快捷磁贴 + 双皮肤。
4. **保守稳健的写操作容错纪律**：仅 `NOT_STARTED` 重试，`UNKNOWN` 一律停机锁死待确认、重启绝不盲目重放。
5. **零依赖端上文档解析 + 知识科普画布（`@eli5`）+ 情绪陪伴（`@狗头军师`）**。

---

## 四、Phase 0 已修复的基线隐患与残留项

### Phase 0 已完成收口（待模拟器/真机端测验实）
1. `DEFAULT_PERSONA_SEED`（43 字）与 `AGENT_SYSTEM`（967 字）已完成拆分与存量自动瘦身迁移（[AgentLoop.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/AgentLoop.kt)）。
2. `AgentLoop.isCanvasSkill` 已解绑非画布技能，`@狗头军师` 恢复全部忆枢记忆工具。
3. [SecretCipher.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/store/SecretCipher.kt) + [ConfigStore.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/store/ConfigStore.kt) 已落地 `AndroidKeyStore` AES-GCM 加密存储与旧明文自动迁移，[SettingsViewModel.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/ui/settings/SettingsViewModel.kt) 已保住 `longModel`。
4. `waitForTarget` 状态回正、`evaluateSensitiveAction` 遮挡防护与 `PlanCard` 失败快照保留已完成（[WritePlanExecutor.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/service/screen/WritePlanExecutor.kt)、[PlanCard.kt](../yunkai-android/app/src/main/java/com/zhuolin/yunkai/ui/chat/PlanCard.kt)）。

### Phase 0.5 模拟器端测补验已收口（2026-12-01，Android 15 / API 35 `pixel_test`）
1. `ConfigStore` + `SecretCipher`：`apiKey` / `searchApiKey` 落盘为 `enc:v1:` AES-GCM 密文且无明文残留；注入旧版明文 `.preferences_pb` 后首次 `load()` 自动迁移加密（`run-as` 复读零明文）。
2. `WritePlanExecutor` + `PlanCard`：暂停恢复（`SendConfirmPaused` → `WaitingForTarget` → `Done`）、切页（Chat → Settings → Chat）保留失败红 `✗`、强杀重启读取 `screen-operation.pending` 锁入 `Unknown` 且零自动重放（核实解除后清理）。
3. `@狗头军师`：真连 DeepSeek 对话正常触发 `core_memory_append` 写入 `human` 块，Room 与记忆管理页确认 `persona` 初始保持 `43/600`。
4. `FlashActivity` 遮挡防护：新增 `evaluateSensitiveAction(..., panelOccluding = FlashActivity.panelForeground)` 纵深校验与单测；悬浮球拉起 `FlashActivity` 遮挡下实测严格 `fail-closed` 触发 `SensitivePaused`。
5. 补齐 Windows 主机 JVM `OperationJournal.syncDirectory` NTFS 兼容性与 `OpenApp` 250ms 轮询等待（最长 3.5s）；`testDebugUnitTest --rerun-tasks` 全量 `291/291` 绿与 `assembleDebug` 通过。

### Phase 1 感知—执行—输入闭环已收口（2026-12-01，Android 15 / API 35 `pixel_test`）
1. **三级感知漏斗与防截屏接管**：`ScreenTools`（`read_screen` / `capture_screen`）落地 `A11y` → 离线打包版 `ML Kit Chinese`（`OfflineOcrEngine`，免 GMS）+ 空间归并（`OcrSpatialMerger`）→ VLM 兜底与局部红框二次复核（`VisualGrounding` + `ScreenCapture.cropWithRedBox`）；显式识别 API 31+ `ERROR_TAKE_SCREENSHOT_SECURE_WINDOW` 与内容区全黑（`FrameGrid.isMostlyBlack`），直接返回 `secure_screen: true` / `requires_human_takeover: true`（`has_image=False`，不向模型上传黑屏图），并覆盖分屏多窗口黑名单检测、密码区像素脱敏（`ScreenCapture.redactRects`）与取消安全 `Bitmap` 回收。
2. **动作后页面差分闭环**：`PageDiffVerifier` + `AndroidPostActionVerifier` + `WritePlanExecutor` + `PlanTool` 实现 `OpenApp` 后稳定等待（`awaitWindowStable`）及写动作前后指纹差分（包名 + 含 `checked`/`selected` 的节点哈希 + 稀疏页面 `lumaGrid`）；命中 `no_effect` / `unexpected_overlay` / `secure_screen` 立即中止同计划剩余旧坐标并随 `PlanState.Stopped` / `TargetChanged` 原子返回最新快照触发重规划或人工接管，彻底替换旧版硬编码 `"result_verified": false`。
3. **自绘/WebView 分层输入与附件提示注入防护**：`TextInputLayer` 预留 `DirectTextInjector`（Phase 2 免剪贴板注入钩子），放宽 `ACTION_SET_TEXT` 回读判定（前后变化 + 局部裁剪 OCR 复核，剔除截断误判）并新增设置项默认关闭的「自绘/网页输入框剪贴板回退」（`ConfigStore.clipboardInputFallback` + `ScreenSenseCard`，严格校验证明原剪贴板可读 + `PrivacyGate(STRICT)` + `ScreenGuard` + `borrowLabel` 所有权校验 + `EXTRA_IS_SENSITIVE` + `NonCancellable` 还原）；`ChatAttachments` + `ChatViewModelSend` 为文档附件提取文本统一前缀 `AgentLoop.UNTRUSTED_TOOL_PREFIX`。
4. **Codex 协同审查与端到端实证**：经 `lzl-codex`（`gpt-6.2-astra` `xhigh`、`read-only`，`session_id=01a231cb-7bf9-7a10-ab33-6a914eb2f845`）审查 25 项意见，主会话逐条实码裁决采纳修复 23 项、驳回 2 项（`P1-04` 系统 A11y 无 `FLAG_SECURE` 字段且强行每步截屏触发 OS 1fps `code=3` 限流；`P1-10` 同包页内跳转不可一刀切判弹窗）；全量 `testDebugUnitTest --rerun-tasks assembleDebug` 通过（`40` 文件、`306/306` 用例零失败，含 `DeepSeekChainTest` `LLM_CHAIN_OK`）；模拟器端到端实证通过（`.audit/evidence/phase1/`：`01_ocr_canvas_result.png` 双语 Canvas `A11y+本地OCR`、 `02_flag_secure_takeover.png`/`02b_flag_secure_chat.png` 无痕页 `FLAG_SECURE` 零传图接管、`03_no_effect_replan.png` 设置首页 `no_effect` 中止旧坐标并重规划打开 `Network & internet`、`04a`/`04b`/`04c_layered_input.png` 开关与 Chrome `form.html` 分层输入 `CloudOpen2026`、`05_deepseek_live.png` 真实 DeepSeek 密文联调）。

### Phase 2 后台独立屏 + 轨迹转技能 + 多模型原生协议已收口（2026-12-02，Android 15 / API 35 `pixel_test`）
1. **双轨执行与后台独立屏（API 34+）**：保留免电脑纯无障碍默认档，新增 Shizuku / 无线 ADB（`VirtualShellMain` UID-2000 `IVirtualScreenShell` AIDL + 单次 `VirtualShellNonceGate` 握手）与隔离 `VirtualDisplay`（`VirtualDisplayController` / `VirtualDisplaySession`）增强档；主屏前台并发冲突拒绝抢占（`IN_USE_ON_MAIN`）、免剪贴板文本注入（`VirtualDirectTextInjector`）、后台 `FLAG_SECURE` 检测自动释放虚拟屏并切回主屏弹独立人工接管通知（`ScreenNotify.notifyTakeover`，`ID_TAKEOVER=4004` 与回合总结通知 `4002` 隔离）。
2. **轨迹蒸馏为 SOP 技能**：`TrajectoryRecorder` + `TrajectoryDistiller` 在多步屏幕任务完成后经轻量模型抽取脱敏动作骨架与避坑经验，经 `PrivacyGate(STRICT)` 二次脱敏与坐标剥离写入 Room v8（`MIGRATION_7_8`）`pending` 草稿；`SkillManageScreen` 支持「通过启用」/「丢弃」，仅 `active` 技能参与 `@技能` 与自动路由复用。
3. **多模型原生协议与角色路由**：新增 `ModelAdapter` 原生适配 OpenAI（`/chat/completions`）、Anthropic（`/v1/messages`）与 Gemini（`:generateContent` / `:streamGenerateContent`），并将智谱专属 `longModel` 泛化为 `MAIN` / `VISION` / `LIGHT` 三角色路由（`ModelConfigCard`、`ConfigStore`、`LlmClient`）。
4. **Codex 协同审查与端到端实证**：Wave 2（2A）经 `lzl-codex`（`gpt-6.2-astra` `xhigh`，`session_id=01a2322e-d4d2-7241-b571-61aa8553febc`）审查 14 项问题并逐一修复闭环（含 `ModelConfigCard` / `YunkaiApp` / `ScreenTools` / `VirtualDisplayController` / `AndroidPostActionVerifier` / `ScreenNotify` 等 E2E 实测发现的 6 处运行时缺陷）；Wave 1（2B/2C）经 `gpt-6.2-sol` `high`（`session_id=01a2322e-ee00-79d3-92cc-cf45b1a77a55`）复核并裁决；离线全量 `testDebugUnitTest --rerun-tasks assembleDebug` 通过（`43` 套件、`344/344` 用例零失败，含 `DeepSeekChainTest` `LLM_CHAIN_OK`）；模拟器实证通过 `.audit/evidence/phase2/`（`00_deepseek_live.png`、`00_model_config_fixed.png`、`01_anthropic_reply.png`、`02_gemini_reply.png`、`03_pending_sop.png`、`04_active_sop.png`、`04b_sop_reused.png`、`05_vd_connected.png`、`06_vd_background_exec.png`、`07_vd_secure_takeover.png`）。

### 仍留待后续阶段处理的小项
- `ClickIndicator` 未使用父窗体状态栏偏移修正（HyperOS 约 `~145px` 偏移，留待真机终验实测校准）；
- 文档附件提取文本已于 Phase 1 补齐 `UNTRUSTED_TOOL_PREFIX` 包裹；
- 历史遗留单文件超 500 行：`ChatScreen.kt` 已于 `2027-01-02` PR #3（`2dd7480`）拆分为 `334` 行；`SettingsScreen.kt` 已于 Phase 2 拆分 `ModelConfigCard.kt` 后降至 `450` 行以下（均已满足 `< 500` 行约定）。

---

## 五、已拍板演进方案（模拟器先行闭环 + 最后一步真机终验）

### 5.1 已确认项目定调与分支策略

- **产品定位**：面向开源社区正面竞争 Mika 的正式开源产品，优先攻克**感知与执行闭环稳健度**，再推进后台双屏与自进化能力。
- **双端解耦**：仅保留核心 Agent/忆枢协议同构，Android 独立深耕，鸿蒙端转入低频维护（不修改 `.ets` 源码）。
- **关于远端参考分支（Option B）**：专注演进 `yunkai-android/`；允许以只读方式参考远端 `origin/integrate/mika-phone-engine` 分支中的 `yunkai-next/` 架构与实现思路，但必须**独立洁净重写进 `yunkai-android/`**，严禁直接合并分支或整目录复制 `yunkai-next/` 文件。

### 5.2 验证分层：模拟器替代范围 vs 最后一步真机必验项

**开发与 Phase 0.5 / Phase 1 / Phase 2 闭环验证先在 Android 14+（API 34+）模拟器完成，最后一步发布前再接主力真机过终验关。**

| 验证层级 | Android 14+ 模拟器能否证明 | 必须留给最后一步真机的终验项 |
|---|---|---|
| **Phase 0.5 端测补验** | **可证**：`AndroidKeyStore` 密文落盘与旧明文迁移（`run-as` 查 `yunkai_cfg.preferences_pb` 不含明文）、`PlanCard` 暂停恢复与切页保留失败红叉、`OperationJournal` 强杀进程重启锁 `Unknown`、`@狗头军师` 记忆写入与 `persona` `43/600`、`FlashActivity` 遮挡态 `fail-closed` | 硬件 TEE / StrongBox Keystore 兼容性 |
| **Phase 1 感知与执行闭环** | **可证**：离线打包 ML Kit 中英 OCR（免 GMS）、OCR 与可点击容器坐标归并、VLM 候选框二次复核、动作前后页面指纹差分闭环（`no_effect` 中止旧坐标并重规划）、`FLAG_SECURE` 黑屏拦截、WebView/自绘输入框分层输入（放宽回读 + 安全暂借剪贴板粘贴与还原） | 真实第三方高频 App（美团/淘宝/小红书/抖音/微信）复杂自绘控件与真实银行 `FLAG_SECURE` 页面 |
| **Phase 2 后台独立屏与复利** | **可证**：Shizuku/ADB `VirtualDisplay`（API 34+ 独立焦点）后台执行不打断前台主屏、免剪贴板输入、轨迹蒸馏 SOP 技能复用、OpenAI/Anthropic/Gemini 多协议角色路由 | 国产魔改 ROM（如 Xiaomi HyperOS）虚拟屏 `KEYCODE_BACK`、无障碍闪断、`~145px` 悬浮偏移、`获取应用列表`权限闸、主力机保活手感 |

### 5.3 执行阶段与验收路径

1. **Phase 0.5（模拟器搭建/启动 + Phase 0 端测补验）**：
   - 在 Windows 开发机拉起 Android 14+（API 34+）AVD 模拟器（构造与单测统一走 `python yunkai-android/tests/fullflow/tools/run_gradle.py` 或 Temurin JDK 21 + `ANDROID_HOME`），装入 `app-debug.apk`；
   - 端到端实证：`ConfigStore` Keystore 加密与明文迁移、`WritePlanExecutor` 暂停恢复与崩溃 `Unknown` 锁、`@狗头军师` 记忆工具可用性、`FlashActivity` 遮挡 `fail-closed`；通过后做本地 `git commit` 固化基线。
2. **Phase 1（感知—执行—输入真闭环，模拟器全量验收 + 本地 commit）**：
   - **三级感知漏斗**：`A11y` → 离线打包版 **ML Kit Text Recognition（中+英）**（免 GMS，文字框与可点击节点空间归并）→ VLM 兜底 + 候选框二次复核；同步补齐 `FLAG_SECURE` 黑屏显式识别与人工接管。
   - **动作后页面差分闭环**：每步动作前后采轻量页面指纹（包名 + 节点摘要哈希 + 无节点时缩略图亮度网格），命中 `no_effect` 或意外弹窗立即中止同计划旧坐标并回传新快照重规划，替换 `"result_verified": false`。
   - **自绘/WebView 分层输入**：修正 `ACTION_SET_TEXT` 过严全等校验（前后变化 + 局部 OCR 回读）；新增用户显式开关的“安全暂借剪贴板粘贴并还原”（仅在原剪贴板可读且内容过 `PrivacyGate` 时触发，带 `EXTRA_IS_SENSITIVE`）；预留免剪贴板注入接口；顺手给附件提取文本补上 `UNTRUSTED_TOOL_PREFIX`。
3. **Phase 2（双轨权限 + 后台独立屏 + 技能复利，模拟器全量验收 + 本地 commit）**：
   - 保留免电脑纯无障碍默认档，新增 **Shizuku 优先（兼顾无线 ADB）+ 后台 `VirtualDisplay` 增强档**；
   - 叠加轨迹蒸馏 SOP 技能（`Pending → Active` 审核与同类任务复用）与原生多协议路由（`ModelAdapter` 支持 OpenAI / Anthropic / Gemini + 主/视觉/轻量角色模型分流）。
4. **Final Gate（最后一步真机终验 → 修复优化 → 最终收口）**：
   - 模拟器全线通过后通知接入主力 Android 真机，实测国产 ROM 保活/偏移、高频真实第三方 App、银行黑名单与 `FLAG_SECURE`、硬件 Keystore 与后台独立屏；逐项根因修复、补回归测试并复验，更新文档后完成最终本地提交。
