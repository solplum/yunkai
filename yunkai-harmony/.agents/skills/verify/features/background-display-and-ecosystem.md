# Background Display Isolation and Ecosystem Kits

`ScreenTools` (`screen_select_display`), `DisplayContainerRouter`, `LiveViewService`, `BackgroundScheduleService`, `YunkaiWorkScheduler`, `A2AProviderAdapter`, and `YunkaiAgentExtension` isolate background screen execution by device capability and integrate HarmonyOS NEXT LiveView, WorkScheduler, ReminderAgent, and AgentFrameworkKit A2A services under fail-closed privacy and crash-lock rules.

## Sub-features

- `background-display-container` probes `const.window.multi_screen_enable` (`DisplayCapabilityProbe`), refuses virtual execution when the target app is already open on the main screen (`IN_USE_ON_MAIN`) or `foregroundBundle` is unknown, verifies created virtual displays via pre/post display-table probes with idempotent `releaseVirtualDisplay` rollback, revokes active containers immediately when `PrivacyScreenGate` enters `KNOWN_SENSITIVE`, and downgrades honestly from `VirtualDisplayContainer` to `CompanionDisplayContainer` (rejecting same-transport collisions) or `UnavailableDisplayContainer` (`-1`).
- `live-view-and-notify-fallback` serializes progress updates via `LiveViewService`, redacts secrets via `PrivacyGate.redact(..., 'strict')`, verifies `LiveViewResult.resultCode === 0` in `SystemLiveViewAdapter`, retains view ownership across transient `update` errors so `finishProgress` calls `stop()`, handles sequence-cap rollover safely, and falls back to `ScreenNotify` isolated channels (`4001` progress, `4002` result) propagating actual notification delivery failures.
- `work-scheduler-and-reminders` configures 2-hour repeating maintenance polls (`MIN_WORK_CYCLE_MS = 7200000`, `isRepeat: true`) targeting `YunkaiWorkScheduler` (`:workScheduler` subprocess doing read-only `TaskOperationRepo.listUnknown` checks without clobbering main-process operations, guarded against `onWorkStop` cancellation) plus redacted `ReminderRequestTimer` notifications on ID `4005` (`ohos.permission.PUBLISH_AGENT_REMINDER`).
- `a2a-provider-adapter` exposes `A2AProviderAdapter` and `YunkaiAgentExtension` (`type: "agent"` in `module.json5`) with strict card metadata (`abilityName: "YunkaiAgentExtension"`), RFC4122 UUID task/message/artifact IDs, secret redaction on input/output, crash-lock rejection (`TaskOperationRepo.isLocked` -> `REJECTED`), concurrent `Cancel` race protection, and static-import `A2AServerLoader` (`@kit.AgentFrameworkKit` -> `@hms:ai.A2A`) gated against non-HMS emulators (`deviceInfo.productModel === 'emulator'` / `sdkApiVersion < 26`).
- `background-keep-alive-and-llm-recovery` declares `ohos.permission.KEEP_BACKGROUND_RUNNING` and `backgroundModes: ["dataTransfer"]` on `EntryAbility` in `module.json5`; `BackgroundKeepAlive` serializes `start`/`stop`/`refreshOnForeground` via an `opTail` mutex, starts a `DATA_TRANSFER` continuous task with `requestSuspendDelay` fallback (guarding stale delay IDs on expiry), subscribes to `continuousTaskCancel`, and stops cleanly in `Chat.aboutToDisappear` / `finally`. `LlmClient` retries retryable transport errors (including HarmonyOS `2300018/2300052/2300055/2300056` disconnect wording) up to 2 times before falling back from streaming to `chatMessage`, never retrying `AGENT_LOOP_CANCELLED`, HTTP 4xx, HTTP 200 JSON 4xx error envelopes, or streams that already emitted output/tool calls.

## How to get to it (user POV)

- Background display probing is exposed to the agent loop via the `screen_select_display` tool when a Companion HDC Relay is configured in `Settings` -> `屏幕感知与云开输入法`.
- `YunkaiWorkScheduler`, `YunkaiAgentExtension`, and `ohos.permission.PUBLISH_AGENT_REMINDER` are registered in the installed application bundle (`bm dump -n com.zhuolin.yunkai`).
- During runtime UI automation, `WritePlanExecutor`, `DeterministicReplayer`, `VirtualDisplayContainer`, `CompanionDisplayContainer`, and `YunkaiWorkScheduler` publish isolated `ScreenNotify` IDs (`4001`/`4002`/`4004`), while `LiveViewService` (`PROGRESS` live view + fallback) and `BackgroundScheduleService` (`7200000` ms repeating work + `4005` timer reminders) are currently exercised by `phaseH4Test` awaiting end-to-end HMS hardware wiring.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Both `entry-default-signed.hap` and `entry-ohosTest-signed.hap` are built and installed cleanly (`harmony_verify.py build` then `install`).

- **Verify Phase H4 display containers and ecosystem suites via Hypium.** Run `python .agents/skills/verify/scripts/harmony_verify.py test --suite phaseH4Test --evidence-dir out/verify/<run_id>` (or `--suite all`) and confirm `Failure: 0, Error: 0` in `aa_test_phaseH4Test.log`.
- **Verify registered extensions and permissions on target.** Run `hdc -t <serial> shell "bm dump -n com.zhuolin.yunkai"` and verify `YunkaiWorkScheduler` (`extensionTypeName: "workScheduler"`), `YunkaiAgentExtension` (`extensionTypeName: "agent"`), `YunkaiInputMethodAbility`, and `ohos.permission.PUBLISH_AGENT_REMINDER` are listed cleanly, then verify main app launch via `harmony_verify.py launch --evidence-dir out/verify/<run_id>`.

## Gotchas

- `ets-loader` only rewrites static `@kit.AgentFrameworkKit` imports to `@hms:ai.A2A`; keep `createA2AServer` isolated inside `A2AServerLoader.ets` and never load it on the x86_64 emulator (`productModel === 'emulator'`) where `SystemCapability.AI.Agent.AgentKit` reports `true` despite `com.huawei.hmsapp.hiai.hsp/agentKitHsp` being absent (native `LoadJSPandaFile` aborts with `SIGABRT`).
- `Eli5` / x86_64 emulators disable `wmMultiScreenEnable` (`canCreateVirtualScreen: false`) and omit proprietary HMS `LiveViewKit` / Xiaoyi A2A host bindings; real virtual-display creation, LiveView capsule rendering, and live HMS Xiaoyi A2A handshake require flagship Huawei hardware (`RM`/retail HarmonyOS device).
- Verified live on HUAWEI Pura 70 (`2MH0224513029186`): `BackgroundKeepAlive` successfully started and stopped `BackgroundMode.DATA_TRANSFER` continuous tasks (`started continuous background task (DATA_TRANSFER)`) across all 4 E2E journeys (34.5s to 81.8s) with zero background freeze. Note that HarmonyOS cancels `DATA_TRANSFER` tasks if no progress notification updates for >10 minutes (`SYSTEM_CANCEL_DATA_TRANSFER_NOT_UPDATE`).
