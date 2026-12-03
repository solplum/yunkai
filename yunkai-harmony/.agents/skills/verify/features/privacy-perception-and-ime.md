# Privacy-aware perception funnel and Yunkai IME

`Settings` exposes the `屏幕感知与云开输入法` card to toggle IME automation security mode (`基础 BASIC` / `完整 FULL`), backed by a native `libyunkai_screen_privacy.so` NAPI monitor, a fail-closed three-state `PrivacyScreenGate`, a three-tier perception funnel (`Tree -> Offline OCR -> VLM`), and an optional `YunkaiInputMethodAbility` providing a native keyboard top bar and clipboard-free Chinese/Emoji/multiline insertion.

## Sub-features

- `native-avscreen-privacy-gate` links `libnative_avscreen_capture.so` for both `arm64-v8a` and `x86_64`, subscribes to `OH_AVScreenCapture_SetPrivacyProtectCallback`, state transitions (`ENTER_PRIVATE_SCENE`, `EXIT_PRIVATE_SCENE`, `PAUSED`, `RESUMED`), and `CONTENT_HIDE`, tracks independent scene/hidden flags with generation invalidation, and fails closed to `UNKNOWN` on reset or `EXIT_PRIVATE_SCENE`.
- `three-tier-perception-funnel` combines Tier-1 control tree checks (using unified strict `PrivacyGate` + `ScreenGuard` + `ScreenBlacklist` predicates), Tier-2 `@kit.CoreVisionKit` offline OCR with `cornerPoints` spatial merging (only after `FrameLumaGrid` confirms the frame is non-black), and Tier-3 red-box `VisualGrounding` VLM checks strictly gated by `VERIFIED_PLAIN` and re-verified before egress.
- `yunkai-ime-extension` registers `YunkaiInputMethodAbility` (`type: "inputMethod"`, metadata `ohos.extension.input_method`) loading `pages/YunkaiKeyboard`, enforces password/OTP/unknown-pattern blocking (`7/8/9/11/13/15/-1`), monotonic `editorEpoch` / binding sequences, dual-mode grants (`systemSecurityMode` + `appSecurityMode`), and direct `InputClient.insertText` without touching the clipboard.
- `ime-security-mode-setting` persists `imeSecurityMode` (`BASIC` default or `FULL`) in `ConfigStore` via serialized `opQueue` writes and cross-process cache invalidation (`getImeSecurityModeFresh`).

## How to get to it (user POV)

- Open `HistoryDrawer` from `Chat`, tap `⚙` to open `Settings`, and scroll to the `屏幕感知与云开输入法` card to toggle `基础 BASIC` or `完整 FULL`.
- Switch system input method in device settings to `云开输入法` to reveal `YunkaiKeyboard` with its top bar (`云开 IME`, security mode pill, password-shield indicator, `唤起云开` in `FULL` mode, and basic keys).

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY` and native `libyunkai_screen_privacy.so` is compiled via `entry/build-profile.json5` (`arm64-v8a`, `x86_64`).
- Start from `launch --evidence-dir out/verify/<run_id>`.

- **Verify native privacy bridge, perception funnel, and IME safety guards via Hypium.** Run `python .agents/skills/verify/scripts/harmony_verify.py test --suite phaseH2Test --evidence-dir out/verify/<run_id>` (or `--suite all`) and confirm `Failure: 0, Error: 0` in `aa_test_phaseH2Test.log`.
- **Verify `YunkaiInputMethodAbility` registration on the installed HAP.** Run `hdc -t <target> shell bm dump -n com.zhuolin.yunkai` and confirm `YunkaiInputMethodAbility` (`extensionTypeName: "inputMethod"`, `ohos.extension.input_method`) appears in the extension list.
- **Toggle IME security mode in Settings and verify persistence.** Open `Settings` (`tap --drawer-handle` then `tap --exact --text "⚙"`), `swipe --direction up` twice, `expect --text "屏幕感知与云开输入法" --text "基础 BASIC" --text "完整 FULL"`, tap `完整 FULL`, cold-restart via `launch`, reopen `Settings`, scroll back to inspect persisted button state (`dump` + `shot`), then restore `基础 BASIC`.

## Gotchas

- `x86_64` MUST remain in `entry/build-profile.json5` `abiFilters` alongside `arm64-v8a` so the Windows DevEco x86_64 emulator loads `libyunkai_screen_privacy.so`.
- `YunkaiInputMethodAbility` runs in a separate `:inputMethod` extension process; changing IME mode in `Settings` requires reading with cache eviction (`getImeSecurityModeFresh`) plus platform `SecurityMode.FULL` consent from system input-method settings before agent writes are allowed.
- Real banking `ENTER_PRIVATE_SCENE`, physical keyboard password focus, and system IME picker switching require a Huawei physical device for end-to-end manual confirmation.
