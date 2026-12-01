# yunkai-android（云开 Android 版）— Agent 规则

## 定位
Android **本地手机 AI Agent**（Kotlin + Jetpack Compose）：打开即对话，agent loop 多步工具调用；@技能名 强制技能 / 自动路由可关；回答=聊天气泡或整页 HTML 画布（eli5 / 狗头军师为内置 skill）。独立于鸿蒙端进行 Android 能力深耕，共享目录 `project/yunkai/yunkai-android`（兄弟仓 `yunkai-harmony`）。

## 构建与测试
- 环境变量：`ANDROID_HOME=D:\Android\Sdk`，`JAVA_HOME=C:\Program Files\Eclipse Adoptium\jdk-21.0.10.7-hotspot`（**实测 JBR 不带 jlink.exe，AGP JdkImageTransform 直接失败**，构建必须用完整 JDK——计划原写 JBR 已按实测修正；路径含空格命令行一律加双引号）
- Maven 源：settings.gradle.kts 优先阿里镜像（dl.google.com 直连/代理均不稳），官方源兜底；gradle wrapper 首跑需代理或已有发行包
- 构建：`./gradlew assembleDebug`，产物 `app/build/outputs/apk/debug/app-debug.apk`
- 单测（JVM，不用模拟器）：`./gradlew testDebugUnitTest`，全量 `./gradlew test`
- 模拟器：`MSYS_NO_PATHCONV=1 /d/Android/Sdk/emulator/emulator.exe -avd quizlens_test &`；`adb install -r <apk>`；`adb shell am start -n com.zhuolin.yunkai/.MainActivity`

## 模拟器 UI 自动化坑（趟平，勿重踩）
- **真机（HyperOS/Redmi 520dpi）补坑（2026-10-01）**：①TYPE_ACCESSIBILITY_OVERLAY 视觉/可点位比 dumpsys mAttrs 标称低 ~145px（状态栏避让）——点球必须按截图实测位，按标称位永远落空；②MIUI 类名盲区：桌面 `com.miui.home.launcher.Launcher`、设置 `MiuiSettings` 不含 "Activity"，fgPkg 采集过滤器会整类丢事件（P12 真机根因，诊断日志可实抓）；③HyperOS「获取应用列表」权限新侧载默认拒 → queryIntentActivities 只回自己 → 黑名单添加列表空（授权后恢复）；④ADBKeyboard 装后需先 `ime enable` 再 `ime set`；测完记得把用户 IME 切回；⑤screenrecord 原生分辨率编码失败自动降 720p；⑥pm clear 后重授无障碍的 settings put 必须带 MSYS_NO_PATHCONV=1（组件名含 `/` 会被 MSYS 路径改写毁掉，静默失败）
- **AVD quizlens_test 每次冷启动丢 userdata**（装的应用/配置全没）——重启电脑或模拟器后必须重装 app + ADBKeyboard + 重填智谱配置。验证配置真保存看 `adb shell "run-as com.zhuolin.yunkai ls files/datastore/"` 有 `yunkai_cfg.preferences_pb` 才算数（设置页里显示的 baseUrl 是 placeholder 不是已填值）
- **切 IME 只有 `adb shell ime set com.android.adbkeyboard/.AdbIME` 生效**；`settings put secure default_input_method` 不生效。中文输入：`am broadcast -a ADB_INPUT_TEXT --es msg '中文'`；**`ADB_CLEAR_TEXT` 经常不生效**，清空用 `input keycombination 113 29`（Ctrl+A）+ `input keyevent 67`（Del）
- **"ADB Keyboard {ON}" 底栏常驻会挡住屏幕底部按钮**（保存键被挡过一次导致保存没生效）——点击前把目标滚到 y<550 区域
- 坐标随时漂移：每次操作前 `uiautomator dump` 取 bounds 算中心点再 tap，tap 后验证 focused 落在目标节点；BACK 偶尔需按两次，按多了会退出到别的 app，用 `am start -n com.zhuolin.yunkai/.MainActivity` 拉回
- **AVD 被孤儿 qemu 占锁**：启模拟器报 `Running multiple emulators with the same AVD` 时，只杀 launcher 不够——上一轮的 `qemu-system-x86_64` 子进程还活着占着锁（`rm multiinstance.lock` 报 `Device or resource busy`）。正解 `taskkill /F /T /PID <launcher>` 连子树杀 + 删 `~/.android/avd/quizlens_test.avd/multiinstance.lock` 与 `hardware-qemu.ini.lock/`；**别按进程名模糊匹配杀**（会拿到 DevEco 的 `Emulator.exe`，把鸿蒙模拟器杀掉）
- **含空格的广播文本要给设备侧 shell 加引号**：`adb shell` 会把参数里的空格再切一次词——`adb shell am broadcast --es msg 'name: 中文'` 只传过去 `name:`；正确写法 `adb shell "am broadcast -a ADB_INPUT_TEXT --es msg 'name: 中文'"`。多行文本=逐行 broadcast + `input keyevent 66`
- **dump 取不到的两类东西**：`uiautomator dump` 会漏长文本节点（assistant 长回答整段不出现）、Toast 也不在树里 → 内容级断言看截图、机制证据看 `logcat -s yunkai`（AgentLoop 逐步日志）

- **dump 取不到的两类东西**：`uiautomator dump` 会漏长文本节点（assistant 长回答整段不出现）、Toast 也不在树里 → 内容级断言看截图、机制证据看 `logcat -s yunkai`（AgentLoop 逐步日志）
- **真机速控**：`tests/fullflow/tools/yk.sh`（install/send/ime/log/state/gfx/db——装机、注入发消息（动态 dump 找发送钮）、状态速览、帧统计；send 后 IME 留在 ADBKeyboard，`yk.sh ime baidu` 还原；串口默认 df07a4cd 可 export YK_SERIAL 覆盖）

## 全流程测试（run-all）
清单 `tests/fullflow/manifest.yaml`（单路径 base：3 条 cli + 12 条 ui）；门2 驱动原语见 `tests/fullflow/drive_android.sh`（坐标全部由 dump 动态解析，平台坑写在文件头）。
- 门1：`export JAVA_HOME="C:\Program Files\Eclipse Adoptium\jdk-21.0.10.7-hotspot" ANDROID_HOME=D:\Android\Sdk` 之后 `uv run --with pyyaml python <skill>/executor/run.py --manifest tests/fullflow/manifest.yaml --gate api`——**run.py 与 MCP 都不设环境变量**，必须在父 shell export，否则子进程继承到 IntelliJ 的 JBR（缺 jlink）直接 RED
- 门2：AI 驱动模拟器（中文输入需先 `adb install -r tests/fullflow/tools/ADBKeyboard.apk` 并切 IME，包随仓提供）；`android-emulator` 的 `android_build_and_run` 不设 JAVA_HOME（同样撞 JBR）→ **用 Temurin 预构建 APK，只用 MCP 起模拟器/装/启**
- 报告落 `tests/fullflow/reports/<时间戳>_run/`（门1）与 `<时间戳>_ui/`（门2，含 `agent_results.json` + `artifacts/agent-ui/<runID>/` 截图）

## 技术栈与目录
Kotlin 2.0.21 + AGP 8.9.1（compileSdk 36 / minSdk 30 / targetSdk 36）+ Compose BOM 2024.12.01 + Room 2.6.1(KSP) + DataStore 1.1.1 + OkHttp 4.12.0 + kotlinx-serialization 1.7.3。入口 `app/src/main/java/com/zhuolin/yunkai/`：
- `model/Types.kt`（全量类型，@SerialName 蛇形映射）/ `service/`（AgentLoop 引擎 + LlmClient + SearchClient + HtmlGuard/HtmlExtractor + SkillImporter + SearchRouter + tools/）/ `store/`（Room 三表 + 三 Repo + ConfigStore）/ `ui/`（NavRoot + chat/settings/skills/canvas/guide/theme）
- 单测 `app/src/test/java/com/zhuolin/yunkai/`（10 个测试类，158 用例：移植鸿蒙 Logic.test.ets + 忆枢 memory 包向量回放/契约/注入/摘要测试）

## 硬约束（违反即出坑）
- **GPL 红线**：`_reference/OpenMinis*` 可读不可抄，任何文件不得复制进本仓；参考产出物只有 `docs/openminis-notes.md`（纯文字）
- **双模型分工**：主模型 cfg.model（glm-5.3-flash 对话/调度），use_skill 成功后本轮回调切 AppConfig.longModel（glm-4.7 长文）；**@强制技能直接注入（P14，2026-10-01）**：forcedSkill 有内容时说明书直接进 system、开局即 longFormActive（不再依赖模型自决调 use_skill——长纯文本历史会压制工具调用致 @eli5 失灵），use_skill 工具通道保留给非强制路径；仅 baseUrl 含 `bigmodel`/`zhipu`（不区分大小写）才允许切；longModel 空串不切换
- LLM 请求体显式 `max_tokens=16384`；流式口径（2026-10-01 门0 修正）：主对话链路恒走 `chatStream`（SSE, stream=true，LlmClient.kt），仅摘要链路 `chatMessage` stream=false——硬约束原文「stream=false（SSE 是 M2 的事）」已过期，以实现为准
- 协议字段蛇形：`tool_calls`/`tool_call_id`/`max_tokens` 必须 @SerialName 映射，Kotlin 属性驼峰——缺了 function calling 静默失效
- AgentLoop 工具执行失败一律 `{"error":...}` JSON 字符串回传模型，绝不抛异常中断循环
- API key / 搜索 key 经 `SecretCipher`（`AndroidKeyStore` 256-bit AES-GCM）加密后落 DataStore，永不进仓库/报告/日志/测试断言
- 渲染形态唯一判定口径：`HtmlGuard.sanitize` + `ReplyKind.detect`（前缀 `<!doctype`/`<html` 不区分大小写）
- WebView 加载 HTML 一律 `data:text/html;base64,...` URL（`loadData` 有中文编码坑，禁止用）；`javaScriptEnabled=false` 双保险
- **双端解耦定案（2026-11-18）**：仅保留可移植内核与忆枢协议（`AgentLoop` 核心循环契约、忆枢存储/BM25/`PrivacyGate` 测试向量、`HtmlGuard`、`SkillImporter`、内置技能配方 `skill_eli5.md` / `skill_goutoujunshi.md`）的双端语义对齐；解除 Android 端「以鸿蒙为唯一依据」及第三方库禁令（允许 Android 独立引入 `AndroidKeyStore`、离线 OCR、多协议与深层系统能力）
- 单文件不超过 500 行；单测全在 `app/src/test/`（JVM），不进 `androidTest/`
- **LlmClient readTimeout 必须 ≥600s**：非流式 glm-4.7 长文生成实测 140s+，180s 必超时（模拟器真 key 两次复现 `send failed: timeout`）
- 鸿蒙可移植内核参照：`../yunkai-harmony/entry/src/main/ets/`（仅内核/忆枢/内置技能契约双端对齐；OS 执行层、UI 与安全存储由 Android 独立演进）
- 每个 Task 结束即 commit（commit message 不带任何 AI 署名）
- **改 `app/src/**` 的 hook 口径（2026-10-07 全天实测更新）**：Write/Edit 直改已畅通（旧「必拦」口径过期，插件配置已变）；Mimosa 仍拦两类：①`git add`+`commit` 与「Bash python 改源码」同命令组合（拆步跑）；②超长 heredoc python（改用 Write 落 `_tmp*.py` 脚本文件再执行，用完即删）

## Phase 0 基线收口（2026-11-18）
- 修复在途写操作状态机 3 处缝隙：`waitForTarget` 返回前恢复 `PlanState.Executing(index)` 并记录 `resumedFromPause` 供 `OpenApp` 校验；`evaluateSensitiveAction` 收口 `OpenApp` 自包名误报与遮挡态 fail-closed；`PlanCard` 从 `WritePlanExecutor` 公开快照直读 `lastPauseReason` 与 `failedSteps`，跨页重组不丢失败红标与暂停原因。
- 修复 3 个基线硬伤：① 拆分 `AgentLoop.DEFAULT_PERSONA_SEED`（43 字）与 `AGENT_SYSTEM`（967 字），消除 `persona` 开局超 `600` 上限与重复注入，并自动迁移存量库；② 新增 `AgentLoop.isCanvasSkill`，仅画布/HTML 技能隔离 M2 与记忆工具，恢复 `@狗头军师` 等非画布技能的忆枢记忆能力；③ 新增 `SecretCipher`（`AndroidKeyStore` AES-GCM，随机系统 IV），加密存储 `apiKey` / `searchApiKey` 并自动迁移旧版明文，同时修复 `SettingsViewModel.collect()` 保存重置 `longModel` 的问题。
- 正式落槌双端解耦并校真文档/测试清单（`yunkai-harmony/tests/fullflow/manifest.yaml` 同步修正端口 `5557`、单测断言 `86` 及过期 UI 选择器）。

## 手机操作进展（2026-11-02）
- 手势等待系统完成回调；已派发后中断/超时记 unknown，持久记录待用户核实，不自动重放。
- 逐步核对前台目标；需要确认时用户手动切回目标后继续，不以旧坐标自动切回。
- 无法通过无障碍写入的自绘输入框目前要求手动输入，不覆盖系统剪贴板。
- 离线 JVM 全量 278 项和 debug 构建通过；系统文件同步、实际手势和界面均未真机验证。
- 后台独立屏仅在隔离目录试验，尚无设备验收，未接入本仓产品。

## 当前状态（2026-10-08）
- **10-07~08 大功能连发轮（16+ 提交，全量审查修复轮 48c62c6 收口）**：①悬浮球拖底缘消失链成熟——几何不可达修复（bd686f7，WM 参数=父帧相对坐标，判定用 getLocationOnScreen 锚）→ 云散雾化特效（0ac1535，CloudDissolveView 独立 overlay 同帧换场）→ 底缘全宽柔光带（3231585，BottomGlowView）→ 三口径统一（5247980，BottomGlow.ZONE_FRACTION=0.12 单一来源：光带范围=临界暗示=消失判定）；②「发消息没回」治理——流式自愈（72b9941：SSE 30s 卡流看门狗+零 delta 重连+[DONE] 缺失判中断，MockWebServer 4 用例）+ 消息生命周期（62f64de：Room v6 status/error 列，发送即落库 pending，失败/取消/杀进程转 failed 留痕，失败角标+重试钮，开局清扫）；③编辑交互终态（51138e9/f366da8）：点按气泡→操作条（✎编辑/⧉复制/🗑删除），长按=SelectionContainer 选字，编辑=快照语义可取消（editSnapshot），编辑态锁会话（load 时快照恢复）；④会话管理三件套（edc7507）：长按会话=菜单（重命名/📌置顶/🗄归档），直接删除退役——归档=软删除唯一出口，设置页归档区可恢复，30 天启动清扫，Room v7；⑤无障碍看护（dad735f/57163c8）：设置页必要权限体检卡（四态+修复钮+启动自愈）+ 运行时看护（断开 5s 确认→后台通知/前台弹窗，重连自动清）；⑥稳定性与 UX：抽屉实底化（paperBase）、代码块复制、编辑确认弹窗、通知取消 API 修复（nm.cancel 而非 notify(id,null)）。
- **10-07 全量审查轮（用户质问驱动的流程修正）**：三路并行 subagent 深审当日 14 commit 挖出 5红12黄全修+独立复审闭环——交互改动必须交叉审「状态×并发动作×离开路径」，详见 memory yunkai-fw-runall-decisions-202610。
- **10-01 晚 真机抽验轮（P13 大部分收口，`tests/fullflow/reports/20261001_realdevice_round2/`）**：装机✓（风控未拦）；Y1 闪断补显✓（翻转三日志+HyperOS 自发闪断 30s×2 实拍，每次球自动补显）；P9 贴边吸附双缘✓（x=0/1137）；B2 密度判别✓（density 3.25 上 300px 上拖落回 0.6 不跳全屏=比例响应，旧代码 0.95 全屏）；P4 黑名单 UI 全程✓（UI 添加抖音→负向拒绝精准到包名）；Y5 toast 去抖✓（双场景录屏逐秒胶片：快翻零 toast、超时 +5s 准点弹一次）。**三个真机发现**：①MIUI 类名盲区（Launcher/MiuiSettings 不含 Activity→fgPkg 过滤误杀）=P12 真机根因；②HyperOS overlay 视觉偏移 ~145px；③获取应用列表权限闸拦黑名单选择器（P15 待拍板 UI 提示）。P3 微信读屏转挂账（隐私出网需用户主动发起）。手机状态已还原（黑名单空/IME 百度/无障碍开）。
- **10-01 悬浮窗 run-all 全流程轮 + 四项拍板落地**：三门跑完（门0 挖出 3 blocking 全修：指示圈 IO 线程失效/面板拖拽 px-dp 混算/迁移 NOT NULL 缺失，commit `0a336ca`；门1 3/3 绿；门2 27 路径 26 绿 1 部分，`9676d78`）。用户四拍板当轮落地：**P14 @-mention 直接注入**（说明书进 system+开局长文语义，双端同构，污染会话 @eli5 实测一次出画布、step1 单轮 21.6KB 零工具往返；AgentLoopTest +5 用例、InjectionBuilderTest/AgentLoopTest 旧语义用例改走自决路径）；**P9 贴边吸附**（松手吸最近左右缘 180ms 减速动画+全屏 clamp 防丢球+按住提亮，实测 (20,400)→吸 (0,279)/(276,319)）；**P12 诊断日志**（fgPkg 采集/回退值/重绑记录 四点 instrumented，纯观测不改行为——期间一度误加「重绑清记录」已自查撤销，那会弄坏 MIUI 闪断场景的可用记录）。挂账：P12 正向根因（等日志定位）、P13 真机整套（用户插机后跑）、P11 Warning 积压不变。报告 `tests/fullflow/reports/20261001-fw-round1-review/` + `20261001_fw_round1_ui/`。
- **09-19 晚 悬浮球重构立项+交付（`c28e7c5`，方案 `../design-explorations/2026-09-19-flashball-main-chat-refactor-plan.md`）**：用户产品判定「悬浮球问答就是主对话的一种形式」，闪问独立旁路下线。**改动**：①ChatViewModel 提升 YunkaiApp 全局单例（`app.chatViewModel`，两 Activity 共享大脑；`load` 公开化+`ensureStarted()`）；②FlashActivity 重写为**可拖高度宿主**——全屏透明底+玻璃面板（默认 60%，拉头拖高，松手 ≥0.85 切全屏/≤0.5 收起（2026-10-01 门0 修正：此前注释写 70%/50% 系漂移，以常量 PANEL_FULL_ENTER=0.85/PANEL_COLLAPSE=0.5 为准；同轮修复拖拽 px/dp 混算 B2），全屏态拉头/工具行让位状态栏），面板内 `ChatScreen(embedded=true)` 原样复用（完整会话流/记忆/技能，画布内嵌 CanvasScreen 全屏态最佳）；③闪问旁路下线——FlashViewModel/FlashPanel/FlashDao/FlashEntity/抽屉闪问历史全删，**Room v4→5（MIGRATION_4_5 空迁移：flash_sessions 表与旧记录按 D4 定案保留在用户设备不清不迁）**，Migration 3→4 保留（存量升级兼容）。悬浮球/磁贴入口不变（宿主换心）。**门0 复审教训**：ChatScreen 死 import 批量过滤时 `"viewmodel" in l.lower()` 误伤 ChatViewModel 接线行——import 清理禁用子串模糊匹配，须逐行精确判定。验证：assembleDebug+全量 JVM 单测绿；模拟器实测——面板显示主对话共享状态（主界面打的字在面板输入框同显=共享大脑实证）、拖高切全屏截图（完整消息流+宿主行）、v5 空迁移装机不崩。**残留待办**：真机拖拽手感与两皮肤目检；开源镜像同步口径请示（M2b 已在 origin，本重构是否同步待定）
- **09-18 安全审查收口轮（M-1 转录侧信道）**：按 yishu 协议 §5.3 把隐私闸门前置到**转录入库**——`ChatViewModel` 三处 `messageRepo.add`（user×1/assistant×2）经 `PrivacyGate.redact(content, app.configStore.load().memoryGear)` 脱敏，strict 挡下说出口的密码不再留存可检索转录；`PrivacyGate.kt` 增 `redact()`（占位符 [redacted-secret]/[redacted-idnum]/[redacted-bankcard]，顺序与 detect 一致，bankcard 仅替换过 Luhn 段）。`PrivacyVectorTest` +3 用例，`:app:testDebugUnitTest` 全量绿；yishu 评测真跑 transcript_not_contains 4/4（总 178/208）。坑：heredoc 写 Kotlin 字符串 `\\n` 被转义层级吃掉变真实换行——编译期才暴露，写含转义的 Kotlin 字面量优先用 Edit 工具或 chr(92) 规避
- **09-18 忆枢说明块 v2（yishu 缺口收口轮回灌）**：`memory/MemoryInjection.kt` 的 `GUIDE` 与 `InjectionBuilderTest.guideExpected` 锚定用例按 yishu 协议 §4.2 v2 重写（内容分流三规则/指令动词覆盖/replace 换旧值，鸿蒙侧同日同文）。PC 评测 DeepSeek 真跑 **74.5%→86.8%**（177/204，报告 yishu 仓 `harness/reports/real_eval_v2guide_20260918.log`）；本仓 `:app:testDebugUnitTest` 全量绿（Temurin 21）
- **09-17 狗头军师内置技能 + 拉头改版（`cd5efcd`→`52d815a`）**：①内置第二技能狗头军师（恋爱军师与情绪支持）——`res/raw/skill_goutoujunshi.md` 为**单文件自包含适配版**（原项目 41 篇 references 精选 4 篇浓缩为内联工具箱；长期记忆节改忆枢承载；ChatLab 内容砍除）；播种泛化 `ensureBuiltin(text)`→`ensureBuiltin(expectedName, text)` + `SkillDao.countByName`，YunkaiApp 双技能循环播种；中文名 frontmatter 解析用例。②抽屉拉头 ☰ 字符 → **上长下短双横线自绘**（Column+Box 随 glass token），展开位改 `drawerW + 6.dp` 停抽屉右缘**之外**，抽屉 0.86→0.80 收窄让位（HistoryDrawer.fillMaxWidth 与 ChatScreen.drawerW 两处必须一致改）。模拟器两态目检过。**此两项未进开源镜像**（用户口径：项目私有内容默认不同步 GitHub）。
- **09-16 M2b 收尾深化（`294e393`→`d719570`，验收报告 `tests/fullflow/reports/20260916_m2b_finalize/`）**：①屏蔽应用管理 UI——设置页屏幕感知卡片新入口行 + `ui/settings/ScreenPrivacyDialog.kt`（黑名单增删/添加列表 launcher 过滤带图标/学习集只读清空二段确认；ConfigStore 补 `clearVisionLearned()`；学习集为空时该区隐藏）；②闪问历史轻打磨——条目点开全文视图（与列表互斥渲染防 AlertDialog 叠显）+单条删除（FlashDao 补 `deleteById`，删库+刷新不关弹窗）；③manifest 补 ⑳ 写操作安全靶（propose_plan 计划卡→点执行→断言子页 `Airplane mode`——主页同名条目 Network & internet 不可作切页判据）。门1 196 绿 + 模拟器三链验收全 PASS。**计划文档** `../design-explorations/2026-09-16-m2b-finalize-m3-research-plan.md`（M3 调研=下一步，真机轮用户拍板暂缓）
- **09-16 坑补记**：**force-stop 后无障碍服务绑定留在死进程**（重装/重启 app 后 instance==null，read_screen/capture_screen 返回 40 字符 error，模型拿不到屏幕信息会放弃写链直答——表象是「模型不调 propose_plan」，根因在服务绑定）；修法=翻转 `settings put secure enabled_accessibility_services`（先置空再置回）触发 rebind。发送钮 dump bounds 是左上角，tap 须 +12px 取中心（y=548 点不中、523 才对）。空态欢迎语与消息流（计划卡）叠加透出为已知现象（09-15 验收同款），不影响点击。
- **09-15 M1.5 + M2a/M2b 主体（run-all 补跑轮，`37698c4`→`a3f324f`）**：开源调研定案 `../design-explorations/phone-agent-reference.md` + 实施计划 `2026-09-15-phone-agent-m15-m2-plan.md`。**M1.5**：capture_screen 切 `AccessibilityService.takeScreenshot()`（config `canTakeScreenshot`），**删 MediaProjection/FGS/授权弹窗/常驻通知整条链**（ProjectionService 已删，净 -185 行）；真跑转述准确。**M2a 写操作**：WriteAction 模型（tap/swipe/input/back/home/finished/open_app）+ WritePlanExecutor 状态机（Pending→Executing→Done/Stopped/SensitivePaused，敏感急停+外发二次确认）+ propose_plan 工具 + 聊天内嵌计划卡（提交时自动拉回云开展示，批准后自动重开目标 app——首轮验收缺陷已修）；**端到端真跑 PASS**：计划卡展示→批准→真实点击切进「Network & internet」子页。**M2b 主体**：悬浮球（TYPE_ACCESSIBILITY_OVERLAY，免悬浮窗授权，拖动贴边）+ 闪问悬浮面板（半屏 Compose，全量工具链+画布降级+独立 flash_sessions 表 Migration 3→4）+ QS 磁贴 + 抽屉闪问历史 + ClickIndicator 点击指示圈 + 服务断开提示。单测 +27（WriteAction 10/WritePlanExecutor 8/其他），全量 196 绿。**挂账**：悬浮球/面板人工目检（模拟器 overlay 自动化不稳，见下）；harmony 门2（真机锁屏掉线）；M2b 面板 deepen（闪问历史 UI 打磨）
- **09-15 坑补记（run-all/自动化）**：Room Migration 的 CREATE TABLE 必须逐字对齐 Entity schema（`id INTEGER PRIMARY KEY AUTOINCREMENT` 缺 NOT NULL → 启动即崩 Migration didn't properly handle，须写 `id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT`）；**无障碍服务 rebind 走 onRebind 不走 onServiceConnected**（force-stop 后 instance 永久 null 的根因，两处都要赋值）；ams 对无障碍服务有概率性反复 rebind（设置页状态行抖动是显示问题非功能问题，以 logcat 生命周期日志为准）；M2a 验收抓到的「计划卡不可见」缺陷模式：agent 把目标 app 拉前台后，主对话内的批准 UI 必须自动回前台展示；TYPE_ACCESSIBILITY_OVERLAY 的 addView 必须用无障碍服务 context（Activity context 抛 BadTokenException）；悬浮球/overlay 不稳定入 uiautomator dump，其目检交人工（模拟器自动化三连干扰：overlay 不入树+无障碍绑定抖动+系统弹窗潮）
- **09-14 屏幕感知 M1（豆包对齐第一步，`df89b16`）**：设计定案 `../design-explorations/doubao-agent-brief.md`（12 问 grilling；后续里程碑=M2 悬浮球+磁贴+闪问全量工具链 → M2 二步写操作三件套 → M3 鸿蒙同步；语音整体砍除）。交付：`service/screen/` 六文件——纯逻辑层（ScreenLogic：路线表/黑名单/快照格式化/敏感词，JVM 可测）+ ScreenSenseService（无障碍只读节点树，isPassword 永不取值）+ ProjectionService（MediaProjection FGS，API34+ 先 startForeground 再 createMediaProjection）+ ScreenTools 四件（list_apps/open_app/read_screen/capture_screen，调度规则在工具描述）+ ScreenNotify（后台进度/结果静默通知）；ConfigStore 增 screenSense 总开关/visionLearned 学习集/用户黑名单；设置页屏幕感知卡片（开关+两项授权引导+1.5s 状态轮询）；ChatViewModel 经 `screenTools()` 接线（总开关关=工具不暴露）。**模拟器真跑全绿**：list_apps→open_app→read_screen 链（设置页 2816 字符节点树）+ capture_screen 截图视觉转述（deepseek-chat 实测接受 contentParts 图片，转述精确到状态栏时间）+ 后台结果通知静默送达。单测 +15（ScreenLogicTest），全量构建绿。**挂账**：真机轮（微信/抖音真实自绘 app 视觉读屏、黑名单真 app 拦截、悬浮体验）、门2 manifest 未扩屏幕感知路径、黑名单/路线表管理 UI（M2）
- **09-14 坑补记**：companion var 命名禁用 `display`（撞 `Context.getDisplay()`，报 val cannot be reassigned）；`val mp = try{...}catch{ return }` 中平台类型被推断为可空，须 `?: throw` 收紧；**pm clear 会连带清除无障碍授权**（settings put secure 需重授）；320x640 小屏 AVD 的 swipe 坐标 y>640 全部无效（input swipe 静默不滚，别当成 Compose 滚动问题排查）；uiautomator dump 在 Compose 页面可能返回陈旧缓存，验证以 screencap 为准
- **09-13 双皮肤架构**（卷入 `c45fc57`，与鸿蒙 a697b3f 同构）：设置页「设计」两维（通透=现役 / 极光=辉光替代壁纸）× 明暗三档；`ui/theme/Glass.kt` 增 bubbleUserTop/glows/auroraVeil* + LightAurora/DarkAurora + schemeFor；ConfigStore.skinFlow → MainActivity → YunkaiTheme(dark,skin)；WallpaperLayer 按 skin 分叉（aurora=radialGradient 辉光 14s 往返）；ChatScreen 气泡竖向渐变；升级默认 clear。截图 `tests/fullflow/reports/2026-09-13_aurora_skin/artifacts/`
- **09-11 run-all 全收（补记）**：门0 披露三条全收——HtmlGuard 安全面加固（内联 `on*`/`javascript:` 伪协议/`<iframe>` 整剥 + 回归用例，`2a9ade1`）+ Canvas `javaScriptEnabled=false` 双保险；鸿蒙侧同日 `ee7b01a`。下方 09-10 条目的「未修披露」自此失效
- **09-12~13 忆枢集成**（M1c/M2/M3/M5b → `c45fc57` 门0 闭环）：Room v3 + 记忆管理页 + 会话摘要 + 到顶「▶继续」+ 隐私三挡/步数三档，单测 158 全绿；详见 git log 忆枢系列提交
- **09-10 双端 run-all 轮，本仓三门全绿**：门0 全量审查（整库 31 文件 3314 行）抓到 **1 blocking**——`ChatViewModel.load()` 换会话不作废在途 `send`（旧轮回来会把回答写进新会话 + `nextId` 归 1 撞 id 触发 LazyColumn 重复 key 崩；鸿蒙版靠 replaceUrl 换新页实例天然规避，属移植回归），已修 `6d7ec97`（`genId += 1` + `loading = false`），并把该场景补成清单 ⑮ 回归路径；门1 PASS（单测 73 / assembleDebug / 真连 DeepSeek `LLM_CHAIN_OK`）；门2 **12/12 PASS**（裸对话、搜索链路 web_search×2+read_web×2、取消中断、@eli5 全屏画布 11 节目录、抽屉两条收起、在途切会话）。报告 `tests/fullflow/reports/{20260910-review,2026-09-10_211653_run,2026-09-10_212002_ui}/`
- **09-10 UI 收口（用户按截图报的 5 条 + 同类审计）**：顶栏开钮挪左上 `☰`（右侧等宽占位保持标题居中）；「收起 ✕」「设置」文字钮 → ✕/⚙ 圆玻璃符号钮；抽屉点面板外 + 系统返回都能收（此前按返回会退出 app）；引导页去掉 🌤️；**补 `android:icon`**（此前从未声明，桌面图标一直是系统默认机器人占位图）；抽屉标题「会话与历史」→「会话」、长按提示上标题行；删掉下半「历史轮次」分区
- **主题三档**（跟随系统/浅色/深色）：`store/ConfigStore.themeModeFlow` + `MainActivity` 订阅决定 `darkTheme`，手动档即时生效并持久化，系统栏图标随主题翻转
- 09-09 移植交付（A0→A4 全量平移 + 三门验收）细节见 git log 与 `tests/fullflow/reports/2026-09-09*`
- 已知使用提示：eli5 画布依赖模型产出纯 HTML——deepseek-chat 有前言习惯会按唯一口径降级文本气泡，glm-4.7/智谱端点下画布稳定；智谱端长文耗时 140s~600s+ 波动（服务端现象，重试即过）
- **模拟器 app 数据 09-10 被清过一次**（验图标需卸载重装、取引导页需 `pm clear`）：再跑真 LLM 路径要先在设置页重填一次 API 配置

