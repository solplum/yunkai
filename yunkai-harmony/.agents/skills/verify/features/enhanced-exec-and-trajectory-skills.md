# Enhanced UI Execution, Page-Diff Verification, and Trajectory Skills

`Settings` (`屏幕感知与云开输入法` card) lets users configure an optional Companion HDC Relay endpoint (`HDC Companion 中继地址（可选）`), HUKS-encrypted bearer token (`HDC Companion 密钥`), custom bundle blacklist (`敏感应用包名黑名单（逗号分隔）`), and manual resolution for crash-locked `UNKNOWN` operations, while `WritePlanExecutor`, `PageDiffVerifier`, `ScreenTools`, `TrajectoryDistiller`, and `DeterministicReplayer` execute closed-loop UI plans and reviewable trajectory skills.

## Sub-features

- `hdc-transport-and-relay` provides `HdcTransport` (`NativeHdcDirectTransport` + pure ArkTS `HdcDirectClient` split with `HdcProtocol`, `HdcFrameReader`, `HdcDirectKeyStore`, and `HdcTargetParsers`, coalescing `dumpLayout`/`screenCap` shell round-trips and connecting directly to on-device wireless `hdcd` with HUKS-sealed RSA-3072-PSS-SHA512 auth, plus `CompanionHdcRelayTransport` over HTTPS or loopback / token-authenticated RFC1918 LAN HTTP) alongside `scripts/hdc_relay.py` with constant-time Bearer auth, strict non-negative integer `displayId` validation, display capability probing, and foreground-bundle verification.
- `uitest-screen-driver` implements `ScreenDriver` over `uitest dumpLayout`, `snapshot_display`, and `uitest uiInput`, preserving `TextInput` `hint` semantics, tolerating coexisting IME/overlay windows anchored to the primary bundle, adding `longPressAt`, `inputTextFocused`, and first-class `pressHome` (`uitest uiInput keyEvent Home`), and mapping both HarmonyOS `1` and Android-habit `3` in `resolveHdcKeyEventCommand` to `Home`.
- `page-diff-and-write-executor` wraps multi-step UI plans in a serialized mutex, enforces per-step `isCancelled`, operand validation (including `'home'`), skips `expectedBundle` mismatch checks on `'home'` transitions to `com.ohos.sceneboard`, skips expensive `screenCap` luma checks on dense trees (`nodes.length >= 5`), runs before/after layout digest verification (`PageDiffVerifier`), and documents desktop icon offset guidance (~80-120px above label text) in `AGENT_SYSTEM`.
- `trajectory-distill-and-replay` records redacted execution trajectories (`TrajectoryRecorder` stripping chained bounds and parameterizing `input_text` as `{{input_slot}}`), distills `pending`/`distilled` skills with per-field sensitivity filtering (`TrajectoryDistiller`), renders review details in `SkillManage` (`目标应用` + redacted skeleton preview + `通过启用` / `丢弃`), and deterministically replays only unique-match `active` skills with clean `fallbackToReplan` on UI drift (`DeterministicReplayer`).

## How to get to it (user POV)

- Open `HistoryDrawer` from `Chat`, tap `⚙` to open `Settings`, and scroll to `屏幕感知与云开输入法` to configure `HDC Companion 中继地址（可选）`, `HDC Companion 密钥`, and `敏感应用包名黑名单（逗号分隔）`, or tap `人工核销解锁` when `UNKNOWN` locks exist.
- Open `技能库` (`SkillManage`) from `Settings` to inspect `待审核` / `蒸馏` cards (including target bundle and step skeleton) and tap `通过启用` or `丢弃`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Start from `launch --evidence-dir out/verify/<run_id>`.

- **Verify Phase H3 closed loop and trajectory suite via Hypium.** Run `python .agents/skills/verify/scripts/harmony_verify.py test --suite phaseH3Test --evidence-dir out/verify/<run_id>` (or `--suite all`) and confirm `Failure: 0, Error: 0` in `aa_test_phaseH3Test.log`.
- **Verify relay configuration persistence in Settings.** Open `Settings` (`tap --drawer-handle` then `tap --exact --text "⚙"`), `fill --hint "http://127.0.0.1:18765" --value "http://127.0.0.1:18765" --hide-ime --scroll-find`, `fill --hint "Bearer token（HUKS 密文落盘）" --value "test-token" --hide-ime --scroll-find`, allow 500ms auto-save (or tap `保存` when `baseUrl`/`apiKey`/`model` are already populated), cold-restart via `launch`, reopen `Settings`, scroll back and confirm the URL persists and token renders masked (`*`), then clear test values before finishing.
- **Verify on-device wireless `NativeHdcDirectTransport` (no PC relay / no `hdc rport`).** Confirm `hdc -t <serial> fport ls` is empty and no `hdc_relay.py` is running; enable wireless debugging on the phone, enter the port in `Settings` -> `本机无线调试端口（免电脑直连，可选）`, tap `测试直连`, approve `始终信任` once if prompted, and confirm `直连就绪 (uitest=...)`. For automated round-trip verification (`probe` + `probeCapabilities` + `dumpLayout` + `screenCap` + `clickAt`), write `{"host":"127.0.0.1","port":<port>}` into `data/storage/el2/base/files/hdc_direct_e2e_cfg.json` via `hdc file send -b com.zhuolin.yunkai`, run `aa test -b com.zhuolin.yunkai -m entry_test -s unittest OpenHarmonyTestRunner -s class phaseH3Test -s timeout 30000`, inspect `hdc_direct_e2e_result.json` and `hdc_direct_e2e_cap.jpg`, then delete `hdc_direct_e2e_cfg.json`.
- **Verify live Companion HDC relay round-trip (host PC + `hdc rport`).** Start `python scripts/hdc_relay.py --target <serial> --port 18765 --token <token>` and run `hdc -t <serial> rport tcp:18765 tcp:18765`, verify unauthorized POST returns HTTP 401 and authorized `probe`, `probeCapabilities`, `dumpLayout`, and `screenCap` return HTTP 200, then remove `hdc -t <serial> fport rm tcp:18765 tcp:18765` and stop the relay daemon cleanly.

## Gotchas

- `scripts/hdc_relay.py` refuses non-loopback binding without `--token` and rejects unauthenticated loopback runs unless `--allow-no-auth` is passed explicitly; `CompanionHdcRelayTransport` blocks arbitrary external `http://` hosts and unauthenticated LAN HTTP.
- CLI `uitest` actions only drive primary display `0`; non-zero `displayId` write/dump requests fail closed with `multi_display_input_requires_ohos_uitest_driver` until an internal multi-display `@ohos.UiTest` / `TOKEN_SHELL` driver is present.
- `ohosTest` `getApplicationContext()` writes to `rdb/` rather than `entry/rdb/`, so live `SkillManage` UI verification of a distilled row uses `EntryAbility` RDB storage directly and must never leave test skills behind.
- On HarmonyOS NEXT retail devices (Pura 70), `uitest uiInput keyEvent 1` and `keyEvent Home` return Home while Android `keyCode=3` is a no-op; `ScreenTools.ets` exposes `actionKind: "home"` and `NativeHdcDirectTransport.resolveHdcKeyEventCommand` maps both `1` and `3` to `Home`.
- Verified live on HUAWEI Pura 70 (`2MH0224513029186`, `127.0.0.1:36157`, `fport [Empty]`, zero `hdc_relay.py`): bare prompt `回到桌面并长按当前页某个应用图标，告诉我弹出了什么菜单` completed in 34.5s (`home` + `long_press` `COMPLETED / ui_changed`, shortcut menu `分享 / 添加应用锁 / 卸载` on `天天象棋`, final reply persisted in `messages`).
