# yunkai（云开）— 仓库入口规则

## 定位
本地优先的双端手机 AI Agent：`yunkai-android`（Kotlin + Compose，`minSdk 30` / `targetSdk 36`，`Room v9`）与 `yunkai-harmony`（ArkTS，HarmonyOS NEXT API 26，`RDB v4`）。两端共享 `AgentLoop` 核心契约、忆枢协议向量（`bm25_cases.json` / `migrate_cases.json` / `privacy_cases.json`）、`HtmlGuard` 净化口径及内置技能（`eli5`、`狗头军师`、`theme`）；OS 执行层、UI 与密钥存储各自演进。

## 构建、测试与测速
- Android（须用完整 JDK 21：`JAVA_HOME="C:\Program Files\Eclipse Adoptium\jdk-21.0.10.7-hotspot"`、`ANDROID_HOME="D:\Android\Sdk"`）：
  - `cd yunkai-android && ./gradlew testDebugUnitTest assembleDebug --no-daemon`（`47` 套、`371` 项 JVM 单测）
  - 加 `YUNKAI_BENCH=1` 运行 `CorePerfBenchmark` 17 项冻结测速
- HarmonyOS NEXT：
  - `python yunkai-harmony/.agents/skills/verify/scripts/harmony_verify.py build`（双签名 HAP）
  - `python yunkai-harmony/.agents/skills/verify/scripts/harmony_verify.py test --suite all`（`126` 项 `ohosTest` Hypium）
  - `node yunkai-harmony/scripts/perf_bench.mjs`（17 项 Node 核心测速）

## 规则层级
- Android 细则：[yunkai-android/AGENTS.md](yunkai-android/AGENTS.md)
- HarmonyOS 细则：[yunkai-harmony/AGENTS.md](yunkai-harmony/AGENTS.md)
- HarmonyOS 验证驱动：[yunkai-harmony/.agents/skills/verify/SKILL.md](yunkai-harmony/.agents/skills/verify/SKILL.md)

## 硬约束
- Android 新增或修改的 `.kt` 文件严格 `< 500` 行。
- 凭据仅经设备密钥库加密落盘（Android `AndroidKeyStore` / HarmonyOS HUKS `AES-GCM` `enc:v1:`），严禁提交密钥、`.db`、`.preferences_pb` 或 `.audit/` 快照。
- 外部网页与附件正文统一加 `UNTRUSTED_TOOL_PREFIX`；HTML 画布经 `HtmlGuard` 净化并以 `data:text/html;base64` 加载且禁用 JS。
- 写操作执行前落账本，崩溃或强杀重启后未结算操作锁入 `UNKNOWN`，禁止自动重放。
- 主题变更统一走 `applySkinAndTheme` / `ThemeSpec`（WCAG AA 自动修复），禁止在 `onConfigurationUpdate` 中再次调用 `setColorMode`。
- 禁用 `git add -A`；commit message 零 AI 署名；不直推 `main`，经分支与 PR 合并。
- 调用真机或模拟器前先检查 `hdc`/`adb` 占用，不强杀他人模拟器，不清空真机用户数据，收尾保持 `hdc fport ls` 为 `[Empty]`。

## 当前状态与下一步（2027-01-02）
- `main` 已对齐 `origin/main`（`2dd7480`）：已合入 Android Phase 0–2、HarmonyOS Phase H1–H4 与免电脑原生无线 HDC 直连、双端底层性能极限优化（PR #2）、建筑感极简黑白与 `@theme` 自定义主题系统（PR #3）。
- 联合体检全绿：Android `371/371`、HarmonyOS 模拟器 `126/126`、双端测速各 `17/17` `errors=0`。
- 下一步：真机在线解锁后补验 HUAWEI Pura 70（`2MH0224513029186`）免电脑无线 HDC `dumpLayout`/`screenCap` 延迟与 Android HyperOS ROM 终验。
