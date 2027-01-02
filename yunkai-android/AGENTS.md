# yunkai-android（云开 Android 版）— Agent 规则

## 定位
Android 本地手机 AI Agent（Kotlin 2.0 + Jetpack Compose）：打开即对话，多步工具调用，`@技能名` 强制注入或自动路由，回答为聊天气泡或整页 HTML 画布。与兄弟工程 `../yunkai-harmony` 共享核心 Agent 契约、忆枢协议向量、`HtmlGuard` 及内置技能配方（`eli5` / `狗头军师` / `theme`）；OS 执行层、UI 与密钥存储独立演进。

## 构建、测试与测速
- 环境变量：`ANDROID_HOME=D:\Android\Sdk`，`JAVA_HOME=C:\Program Files\Eclipse Adoptium\jdk-21.0.10.7-hotspot`（须完整 JDK，JBR 缺 `jlink.exe` 导致 AGP `JdkImageTransform` 失败；含空格路径加双引号）。
- Maven 源：`settings.gradle.kts` 优先阿里镜像，官方源兜底。
- 构建与全量单测（JVM，无需模拟器）：`./gradlew testDebugUnitTest assembleDebug --no-daemon`（`47` 套、`371` 项用例）；产物 `app/build/outputs/apk/debug/app-debug.apk`。
- 冻结性能基准：`YUNKAI_BENCH=1 ./gradlew testDebugUnitTest --tests com.zhuolin.yunkai.perf.CorePerfBenchmark --no-daemon`（17 项）。
- 模拟器：`MSYS_NO_PATHCONV=1 /d/Android/Sdk/emulator/emulator.exe -avd quizlens_test &`；`adb install -r <apk>`；`adb shell am start -n com.zhuolin.yunkai/.MainActivity`。

## 模拟器与真机自动化坑
- **HyperOS 真机**：①`TYPE_ACCESSIBILITY_OVERLAY` 视觉与可点位比 dumpsys 标称低 ~145px；②桌面 `Launcher` 与 `MiuiSettings` 不含 `Activity`，采集过滤勿只认 `Activity`；③「获取应用列表」新侧载默认拒绝，黑名单列表空先查权限；④`pm clear` 后重授无障碍须带 `MSYS_NO_PATHCONV=1`。
- **AVD `quizlens_test` 冷启动丢 userdata**：重装后需重配 API（核验 `run-as com.zhuolin.yunkai ls files/datastore/` 有 `yunkai_cfg.preferences_pb`）。
- **ADBKeyboard**：仅 `adb shell ime set com.android.adbkeyboard/.AdbIME` 生效；中文广播含空格时设备侧 shell 须加引号；清空用 `Ctrl+A` + `Del`；底部提示条易挡按钮，点击前滚到 `y < 550`；测完切回用户 IME。
- **孤儿 qemu 锁**：`taskkill /F /T /PID <launcher>` 并删锁文件；禁止按进程名模糊匹配杀（会误杀鸿蒙 `Emulator.exe`）。
- **`uiautomator dump` 盲区**：会漏长文本气泡与 Toast；内容级断言看截图、机制证据看 `logcat -s yunkai`。
- **无障碍绑定**：force-stop 后 rebind 走 `onRebind` 而非 `onServiceConnected`，两处都须赋值 `instance`；旧绑定卡死时翻转 `enabled_accessibility_services` 触发重绑。
- **真机速控与全流程**：`tests/fullflow/tools/yk.sh` 与 `tests/fullflow/manifest.yaml`（门1 `run_gradle.py` 需父 shell 导出 `JAVA_HOME` / `ANDROID_HOME`）。

## 技术栈与目录
Kotlin 2.0.21 + AGP 8.9.1（`minSdk 30` / `targetSdk` / `compileSdk 36`）+ Compose BOM 2024.12.01 + Room 2.6.1（KSP，v9）+ DataStore 1.1.1 + OkHttp 4.12.0 + kotlinx-serialization 1.7.3。源码入口 `app/src/main/java/com/zhuolin/yunkai/`：
- `model/`（`Types.kt`，蛇形字段 `@SerialName` 映射）
- `memory/`（`Bm25` 单遍/倒排/布隆预过滤、`RoomMemoryStore`、`PrivacyGate` 线性脱敏、`Summarizer`、`Migrator`）
- `service/`（`AgentLoop`、`LlmClient`、`SearchClient`、`HtmlGuard`、`HtmlExtractor`、`DocTextExtractor`、`SkillImporter`、`tools/ThemeTools` 等）
- `service/llm/`（`ModelAdapter`、`OpenAiAdapter`、`AnthropicAdapter`、`GeminiAdapter`、`StreamJsonFastPath`）
- `service/screen/`（无障碍、离线 ML Kit OCR + `OcrSpatialMerger`、`VisualGrounding`、`PageDiffVerifier`、`WritePlanExecutor`、`OperationJournal`、`VirtualDisplayController`、`ScreenNotify`、`FloatingBallService`、`BottomGlowView`、`CloudDissolveView`）
- `store/`（`Db` v9 含 `MIGRATION_8_9` 索引、`ConversationRepo`、`MessageRepo`、`SkillRepo`、`TaskOperationRepo`、`ConfigStore`、`SecretCipher`）
- `ui/`（`NavRoot`、`chat/` 含 `ChatScreen` 334 行、`settings/`、`skills/`、`memory/`、`canvas/`、`flash/`、`guide/`、`components/`、`theme/{Glass,MotionPolicy,Theme,ThemeColorMath,ThemeSpec,WallpaperLayer}`）
- 内置技能 `app/src/main/res/raw/{skill_eli5,skill_goutoujunshi,skill_theme}.md`；单测 `app/src/test/`（`47` 套、`371` 项，不进 `androidTest/`）。

## 硬约束
- **单文件 `< 500` 行**：新增或修改的 `.kt` 文件严格 `< 500` 行。
- **GPL 红线**：`_reference/OpenMinis*` 只读参考，禁复制进本仓。
- **多协议与长流式**：显式 `max_tokens=16384`；主对话恒走 `chatStream`（SSE + 30s 看门狗 + 零 delta 重连），`readTimeout >= 600s`；协议字段保持 `@SerialName` 蛇形映射；`StreamJsonFastPath` 须严格遵守 RFC 8259 与禁止转义对象键。
- **双模型与强制技能**：`@技能` 强制注入进 system（`isCanvasSkill` 仅对 HTML 画布技能隔离记忆工具）；智谱端点支持 `longModel` 切换。
- **安全与隐私**：API Key / 搜索 Key 经 `SecretCipher`（`AndroidKeyStore` 256-bit AES-GCM）加密落 DataStore，永不进仓库/报告/日志；转录入库前置 `PrivacyGate.redact`；外部网页/文档正文加 `UNTRUSTED_TOOL_PREFIX`；AgentLoop 工具失败一律回传 `{"error":...}` JSON；HtmlGuard 净化后 WebView 一律用 `data:text/html;base64` 加载且 `javaScriptEnabled=false`。
- **操作与状态机**：写操作执行前落 `OperationJournal`，重启未结算锁入 `UNKNOWN` 禁止自动重放；`Room Migration` 的 `CREATE TABLE` 须逐字对齐 Entity（主键带 `NOT NULL`）。
- **主题系统**：外观通过 `ThemeSpec` / `ThemeColorMath` 统一校验与 WCAG AA 自动修复；不绕过对比度守卫硬写低对比色。
- **提交纪律**：每个 Task 独立 commit（禁 `git add -A`，commit message 零 AI 署名）。

## 当前状态（2027-01-02，main @ `2dd7480`）
- 已合入 Phase 0–2（`SecretCipher`、ML Kit 离线 OCR + `PageDiffVerifier` + `FLAG_SECURE` 接管 + 分层输入、API 34+ Shizuku/ADB `VirtualDisplay`、轨迹蒸馏 SOP、OpenAI/Anthropic/Gemini 原生多协议）、底层性能极限优化与安全加固（PR #2、`eb93532`）、极简建筑感黑白主题与 `@theme` 工具（PR #3、`2dd7480`，同步将 `ChatScreen.kt` 拆至 334 行）。
- 最新联合体检：`gradlew.bat testDebugUnitTest assembleDebug --no-daemon`（含 `YUNKAI_BENCH=1`）`47` 套、`371/371` 全绿，`app-debug.apk` 构建通过，17 项冻结基准 `errors=0`。
- 待真机终验：HyperOS/国产 ROM 无障碍闪断、~145px 悬浮偏移、应用列表权限闸、第三方 App 自绘控件与硬件 Keystore/TEE 兼容性；历史细节见 `git log` 与 `../docs/mika-evolution-plan.md`。
