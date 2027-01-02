---
name: verify
description: Project-local verification skill for yunkai-harmony (HarmonyOS NEXT ArkTS app, bundle com.zhuolin.yunkai). Use when launching, building, running ohosTest (`aa test`), driving UI flows on a DevEco emulator or real device, or capturing layout and screenshot proof via scripts/harmony_verify.py.
---

# Verify yunkai-harmony

Scripted end-to-end verification for `yunkai-harmony` (`com.zhuolin.yunkai`, entry `EntryAbility`, test module `entry_test`). All device orchestration goes through `scripts/harmony_verify.py` using Python 3 standard library only—no hardcoded target IPs, no hardcoded screen pixel coordinates, and no fixed `/data/local/tmp/d.json` reuse.

Invoke the driver from `yunkai-harmony/` (or pass full script path from anywhere):

```bash
python .agents/skills/verify/scripts/harmony_verify.py <subcommand> [options]
```

## Surface & Isolation

- **Primary surface:** HarmonyOS NEXT mobile ArkTS UI (`Index` -> `Chat` / `HistoryDrawer` / `Settings` / `SkillManage` / `MemoryManage` / `Canvas`) plus on-device Hypium unit tests (`entry@ohosTest` via `aa test`).
- **Isolation:** One `com.zhuolin.yunkai` installation runs per target HarmonyOS device or emulator instance; two verification runs cannot drive the same `--target` concurrently without interfering. When multiple valid `hdc` targets are online, `harmony_verify.py` exits `2` and requires `--target <serial>` instead of guessing.
- **Target filtering:** `targets` parses `hdc list targets -v` and automatically excludes `UART` / `COM*` serial entries and `Offline` / `Unauthorized` devices.

## Launch

1. Check online HarmonyOS targets (or start `eli5_emulator` if none are online):

   ```bash
   python .agents/skills/verify/scripts/harmony_verify.py targets
   python .agents/skills/verify/scripts/harmony_verify.py emulator-start --name eli5_emulator --evidence-dir out/verify/<run_id> [--hold]
   ```

   `emulator-start` skips spawning if a valid target is already online (without claiming ownership), otherwise launches `eli5_emulator` detached, waits for `bootevent.boot.completed=true` and `uitest`, and wakes/unlocks the screen. On Windows job-object task runners that reap child processes when a command exits, run `emulator-start --hold` as a background daemon (`IsDaemon: true`); it stays alive until `cleanup` stops the emulator.

2. Build both signed HAPs (`build` checks `oh_modules/@ohos/hypium`, runs `ohpm install` if missing, prepends DevEco JBR `bin` to `PATH`, sets `DEVECO_SDK_HOME`, and passes `--no-daemon` to `hvigorw.js`):

   ```bash
   python .agents/skills/verify/scripts/harmony_verify.py build
   ```

   Always build and install both `entry-default-signed.hap` and `entry-ohosTest-signed.hap` together; building only `entry@ohosTest` mismatches app code and test code.

3. Install, wake/unlock, and launch `EntryAbility`:

   ```bash
   python .agents/skills/verify/scripts/harmony_verify.py install [--target <serial>]
   python .agents/skills/verify/scripts/harmony_verify.py launch --evidence-dir out/verify/<run_id> [--target <serial>]
   ```

   Ready means `launch` polls fresh `dumpLayout` JSON until rendered app UI markers (`想聊点什么？`, `问我任何问题…`, `新对话`, `会话`, `设置`, etc.) appear—not merely `aa start` returning exit code 0.

## Doctor

Run this read-only health check before driving UI or whenever behavior looks off:

```bash
python .agents/skills/verify/scripts/harmony_verify.py doctor [--target <serial>] [--json]
```

`doctor` verifies without mutating state:
- Local toolchain (`DEVECO_SDK_HOME`, DevEco `jbr/bin`, `hvigorw.js`, `ohpm`, `hdc`).
- `oh_modules/@ohos/hypium` present.
- Signed `entry-default-signed.hap` and `entry-ohosTest-signed.hap` exist.
- Exactly one valid online `hdc` target (or the explicit `--target`).
- `com.zhuolin.yunkai` installed (`bm dump -n com.zhuolin.yunkai`, reporting `versionName`/`versionCode`).
- App process running (`pidof com.zhuolin.yunkai`).
- Live UI reachable via unique-temp `dumpLayout` (immediately deleted on device) with rendered app markers.

## Unit Tests (`aa test`)

Run the on-device Hypium test suites (`wake` is automatic to prevent error `10106102` when the screen is off):

```bash
python .agents/skills/verify/scripts/harmony_verify.py test --suite LogicTest --evidence-dir out/verify/<run_id> [--target <serial>]
```

- `--suite` normalizes `LogicTest` -> `logicTest` (plus `phaseH1Test`, `phaseH2Test`, `phaseH3Test`, `phaseH4Test`, `themeModeTest`, `themeSystemTest`, `ActsAbilityTest`, or `all`; `all` currently runs `126` cases).
- Fails if `Tests run: 0`, `Failure > 0`, `Error > 0`, or the summary line is missing.
- Running `aa test` interrupts the foreground `EntryAbility`; re-run `launch` before driving UI features.

## Drive

`harmony_verify.py` dynamically computes screen width/height and element center points from fresh `uitest dumpLayout` JSON (using unique `/data/local/tmp/yunkai_verify_*` paths deleted immediately after `hdc file recv`).

- **Inspect live controls:** `inspect [--out <json>]`
- **Tap by text/type/region/proximity:**
  - `tap --text "设置"` / `tap --exact --text "深色"`
  - `tap --type TextInput` / `tap --text "编辑" --near "human · 用户档案"`
  - `tap --scroll-find --text "技能库"`
  - `tap --drawer-handle` (dynamically locates the `☰` two-bar clickable `Column` in the top bar—left edge when closed, right edge when open)
  - `tap --drawer-scrim` (dynamically taps the dimmed area outside the 80%-wide `HistoryDrawer`)
- **Long press (e.g. non-builtin skill delete):** `long-press --text "<skill_name>"`
- **Text input:** `fill [--type TextInput | --type TextArea | --hint "..."] --value "..." [--multiline] [--hide-ime]` (`--multiline` uses line-by-line `inputText` + `keyEvent 66`; `--hide-ime` sends `Back` after typing so the IME does not block scrolling or bottom buttons)
- **Hardware / navigation keys:** `key --code Back` (or `Home`, `Enter`, or numeric keycode)
- **Directional swipe:** `swipe --direction up|down|left|right` (scaled to live screen dimensions)
- **Layout assertions:** `expect --text "..." [--absent "..."] [--wait 3] [--out <json>]`
- **Evidence capture:** `shot --out <png>` (primary `uitest screenCap`, fallback `snapshot_display`) and `dump --out <json>`

## Evidence

Store all artifacts for a run under a timestamped directory inside gitignored `out/verify/<run_id>/`.

Proof standards:
1. Drive real user flows through `harmony_verify.py` UI actions—never inject state directly into Preferences/RDB or rely on `test`-only shortcuts for UI claims.
2. Capture both **before/action** and **resulting** states (`dump` layout JSON + `shot` PNG), plus `aa_test_<suite>.log` when running unit tests.
3. For mutations (theme/skin, created/imported skill, edited core memory), verify persistence across page re-entry or cold `launch`.
4. If an external precondition is missing or invalid (for example, an unset or expired LLM API key in `Settings` for `chat-and-canvas`), report the unmet precondition and fail that journey rather than mocking or weakening the check.

## Cleanup

Always run `cleanup` after a verification run (including failed runs) so remote `/data/local/tmp/yunkai_verify_*` files, app processes, and verification-owned emulator instances are cleaned up while preserving local proof artifacts:

```bash
python .agents/skills/verify/scripts/harmony_verify.py cleanup --evidence-dir out/verify/<run_id> [--target <serial>]
```

- Force-stops `com.zhuolin.yunkai` and deletes `/data/local/tmp/yunkai_verify_*` on the target, then asserts no matching temp files remain.
- Stops `eli5_emulator` automatically if `session.json` records `started_emulator` (override with `--keep-emulator` to leave it running or `--stop-emulator` to force stop).
- Never removes `--evidence-dir`; prints surviving files in `--evidence-dir` to confirm proof remains intact.

## Helpers & Feature Map

- Driver script: `.agents/skills/verify/scripts/harmony_verify.py`
- Feature map index: `.agents/skills/verify/features/README.md` (covers `guide-and-drawer`, `appearance-theme-skin`, `skill-library`, `chat-and-canvas`, `memory-yishu`, `model-protocol-and-security`, `privacy-perception-and-ime`, `enhanced-exec-and-trajectory-skills`, `background-display-and-ecosystem`)
- To keep the feature map and driver aligned as `yunkai-harmony` evolves, run `/maintain-verification-skill`.
