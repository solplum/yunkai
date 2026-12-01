# 云开 Android 版（yunkai-android）

Android 原生本地手机 AI Agent（Kotlin 2.0 + Jetpack Compose）：打开即对话，与 [yunkai-harmony](../yunkai-harmony) 共享核心 Agent/忆枢协议，OS 执行层与安全存储由 Android 独立演进。

## 它是什么

打开即对话的手机 AI Agent：

- **AgentLoop 引擎**：LLM function-calling 主循环（支持 10/25/50 三档步数，默认 25 + 到顶续跑），内置 `web_search`（必应免 key 爬取 + DeepSeek 官方 API 双轨）/ `read_web` / `use_skill` 工具；工具失败以 `{"error":...}` 回传模型自行调整，绝不中断循环；支持 SSE 流式看门狗、零 delta 重连与取消中断。
- **屏幕感知与三档安全写操作**：无障碍读屏 + `takeScreenshot()` 视觉接地（`VisualGrounding`）+ 隐私黑名单；写操作经 `propose_plan` 计划卡按三档（`AI 自审` / `事事过问` / `完全访问`）自动执行与急停，配合 `OperationJournal` 崩溃日志锁防止未知态盲目重放。
- **双模型分工**：主模型对话与调度；仅 HTML 画布类技能（如 `@eli5`）进入长文隔离并切长文模型（智谱端点），对话/SOP 类技能（如 `@狗头军师`）完整保留忆枢记忆工具。
- **忆枢记忆引擎**：Room v7 持久化 `core`（`human` / `persona`）+ BM25 检索 `archival` + 会话摘要 + 三级隐私挡位（含入库前置脱敏）。
- **技能与 HTML 画布**：内置 `eli5` 与 `狗头军师` 双技能 + 自建/粘贴导入；HTML 讲解渲染成整页画布（`HtmlGuard` + WebView `data:base64` 加载，禁用 JS）。
- **会话与安全存储**：API Key 与搜索 Key 经 `AndroidKeyStore` AES-GCM 加密落 DataStore；支持悬浮球半屏/全屏面板、会话置顶/重命名/归档、通透与极光双皮肤及三档主题。

## 构建

```bash
# 需 ANDROID_HOME 与完整 JDK 17/21（可用 tests/fullflow/tools/run_gradle.py 自动探测）
./gradlew assembleDebug        # 产物 app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest    # JVM 单测（290+ 用例，无需模拟器）
```

minSdk 30（Android 11+），targetSdk/compileSdk 36。首启在设置页填 OpenAI 兼容 API 地址/密钥/模型即可用；搜索默认必应免 key。

## 文档

- `docs/openminis-notes.md`：OpenMinis（GPLv3）只读调研笔记
- `../yunkai-harmony/`：可移植内核与忆枢评测向量的对照参考（OS 执行层、UI 与安全存储不再强制全栈同步）


## 手机操作可靠性（2026-11-02）

Android 操作计划等待手势完成回调；结果未知时停止并保留待核实记录，重启后不会自动重放。
每步操作前核对目标前台应用；确认后需要手动切回目标应用。
为避免覆盖用户剪贴板，无法通过无障碍输入的自绘输入框目前提示用户手动输入。
这些改动已通过离线单测与构建，尚未进行真机验收；后台独立屏幕仍是隔离原型。
