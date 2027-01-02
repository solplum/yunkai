# 云开 Android 版（yunkai-android）

Android 原生本地手机 AI Agent（Kotlin 2.0 + Jetpack Compose）：打开即对话，与 [yunkai-harmony](../yunkai-harmony) 共享核心 Agent 契约、忆枢协议向量、`HtmlGuard` 与内置技能配方，OS 执行层、UI 与安全存储由 Android 独立演进。

## 核心能力

- **AgentLoop 与多协议流式引擎**：原生适配 OpenAI / Anthropic / Gemini（`MAIN` / `VISION` / `LIGHT` / `LONG` 角色路由），配备严格 RFC 8259 流式快速路径（`StreamJsonFastPath`）、SSE 30s 卡流看门狗、零 delta 重连与取消中断；支持 10/25/50 三档步数与必应/DeepSeek 双轨联网。
- **三级屏幕感知与闭环执行**：无障碍节点树 + 离线打包 ML Kit 中英 OCR（`OcrSpatialMerger` 空间归并）+ VLM 候选框二次复核；动作前后由 `PageDiffVerifier` 校验指纹与亮度网格，命中 `no_effect` / 意外弹窗 / `FLAG_SECURE` 黑屏立即中止旧坐标并重规划或人工接管；写操作经 `OperationJournal` 落盘，崩溃重启后锁入 `UNKNOWN` 拒绝盲目重放。
- **后台独立屏（API 34+）**：支持 Shizuku / 无线 ADB `VirtualDisplay` 隔离执行，主屏占用拒劫持，命中隐私保护自动回收并切回人工接管。
- **忆枢记忆引擎**：Room v9（含 `MIGRATION_8_9` 索引）持久化 `core`（`human` / `persona`）与 `archival`，BM25 采用单遍冷搜索、可复用倒排索引与布隆位掩码预过滤；`PrivacyGate` 覆盖严格/标准/自由三挡与入库前置脱敏。
- **技能、画布与主题系统**：内置 `eli5`、`狗头军师` 与 `theme` 三技能，支持自建、粘贴导入及轨迹蒸馏 `Pending -> Active` SOP 技能；HTML 画布经 `HtmlGuard` 净化并以 `data:text/html;base64` 加载（禁用 JS）；外观采用极简建筑感 `高级白` / `高级黑` 基座、`@theme` 声明式自定义主题（WCAG AA 自动修复）与动效偏好控制。
- **安全存储与悬浮交互**：API Key 与搜索 Key 经 `AndroidKeyStore` AES-GCM 加密落 DataStore；支持悬浮球半屏/全屏共享大脑面板、快捷磁贴与会话置顶/重命名/归档。

## 构建、测试与测速

```bash
# 需 ANDROID_HOME 与完整 JDK 21（可用 tests/fullflow/tools/run_gradle.py 自动探测）
./gradlew assembleDebug                  # 产物 app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest --no-daemon  # 47 套 / 371 项 JVM 单测（2027-01-02 全绿）
YUNKAI_BENCH=1 ./gradlew testDebugUnitTest --tests com.zhuolin.yunkai.perf.CorePerfBenchmark --no-daemon
```

`minSdk 30`（Android 11+），`targetSdk` / `compileSdk 36`。首启在设置页选择协议并填入 API 地址、密钥与模型即可使用；搜索默认必应免 key。

## 相关文档

- `docs/openminis-notes.md`：OpenMinis（GPLv3）只读调研笔记
- `../yunkai-harmony/`：可移植内核与忆枢评测向量的对照参考
- [../docs/mika-evolution-plan.md](../docs/mika-evolution-plan.md)：Phase 0–2 演进与对标记录
