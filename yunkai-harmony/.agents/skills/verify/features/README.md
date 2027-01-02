# yunkai-harmony verification map

This directory is the maintained source for verifying the user-facing behavior of `yunkai-harmony` (`com.zhuolin.yunkai`). Read this index before driving the app, then follow the matching feature recipe.

## Baseline preconditions

- Work from `yunkai-harmony/` with DevEco Studio SDK, JBR, `hvigorw.js`, `ohpm`, and `hdc` available.
- Set a per-run evidence directory under `out/verify/<run_id>/` (gitignored) so artifacts and `session.json` do not collide.
- Resolve a single online HarmonyOS target via `harmony_verify.py targets` (excluding `UART` / `COM*`), or start `eli5_emulator` with `harmony_verify.py emulator-start --name eli5_emulator --evidence-dir out/verify/<run_id>`.
- Build and install matching `entry-default-signed.hap` and `entry-ohosTest-signed.hap` (`harmony_verify.py build` then `harmony_verify.py install`), ensuring `oh_modules/@ohos/hypium` is installed.
- Launch `EntryAbility` (`harmony_verify.py launch --evidence-dir out/verify/<run_id>`) and run `harmony_verify.py doctor` before driving UI flows.
- Never drive a target with multiple online devices unless `--target <serial>` is passed explicitly.

## Driving conventions

- Start each feature journey from a clean `launch` state unless its preconditions state otherwise.
- Locate controls dynamically using `harmony_verify.py` text, type, hint, region, proximity (`--near`), or `--drawer-handle` / `--drawer-scrim` flags—never hardcode screen pixel coordinates or `127.0.0.1:5557`.
- Always pass `--hide-ime` on `fill` before scrolling or tapping controls below a form.
- Restore mutated settings or test records (theme, skin, created skills, edited memory blocks) before finishing, and run `harmony_verify.py cleanup --evidence-dir out/verify/<run_id>` at the end without deleting local evidence.

## Proof and skip reporting

- Capture both action/intermediate state and resulting end state (`dump` layout JSON + `shot` PNG).
- Unit test proof includes the `aa_test_<suite>.log` file and exact `Tests run / Failure / Error` counts.
- Persistence proof (`appearance-theme-skin`, `skill-library`, `memory-yishu`) requires re-entering the page or running a cold `launch` and observing the saved value again.
- Report an unreachable or blocked path (such as missing/expired live LLM API credentials in `chat-and-canvas`) with the exact command run and unmet precondition; never weaken or mock a journey to force a pass.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior, followed by exactly four H2 sections in order:

1. `Sub-features`
2. `How to get to it (user POV)`
3. `Driving it with harmony_verify.py`
4. `Gotchas`

## Features

- [Guide and drawer](./guide-and-drawer.md) covers cold-start `GuidePage`, opening `HistoryDrawer` via the dynamic top-left handle, retired-copy checks, three-way dismissal, and starting a new conversation.
- [Appearance, theme, and motion](./appearance-theme-skin.md) covers monochrome base modes (`跟随系统` / `高级白` / `高级黑`), `@theme` custom themes (`PlanPicker`), `动效偏好` (`跟随系统` / `完整` / `减弱`), and cold-start persistence.
- [Skill library](./skill-library.md) covers viewing built-in skills (`eli5`, `狗头军师`), creating a custom skill, paste-importing a `SKILL.md`, and long-press deleting non-builtin skills.
- [Chat and canvas](./chat-and-canvas.md) covers prompt input and chips, attachment panel, bare LLM replies, `@eli5` canvas card generation, and fullscreen `Canvas` rendering.
- [Memory (Yishu)](./memory-yishu.md) covers memory privacy gears, task step limits, `MemoryManage` core blocks (`human` / `persona`), and archival search/clear controls.
- [Model protocol, security, and receipts](./model-protocol-and-security.md) covers HUKS encrypted key storage, OpenAI/Anthropic/Gemini protocol and `MAIN`/`VISION`/`LIGHT`/`LONG` role routing, privacy context hardening, and RDB v4 crash-locked `UNKNOWN` receipts.
- [Privacy-aware perception funnel and Yunkai IME](./privacy-perception-and-ime.md) covers native `libyunkai_screen_privacy.so` privacy monitoring, fail-closed `PrivacyScreenGate`, `Tree -> Offline OCR -> VLM` funneling, and `YunkaiInputMethodAbility` clipboard-free injection.
- [Enhanced UI execution and trajectory skills](./enhanced-exec-and-trajectory-skills.md) covers Companion HDC relay transport, `UiTestScreenDriver`, serialized `WritePlanExecutor` page-diff closed loop, `ScreenNotify` isolated channels, `TrajectoryDistiller` pending skill review, and `DeterministicReplayer`.
- [Background display isolation and ecosystem kits](./background-display-and-ecosystem.md) covers `DisplayCapabilityProbe`, `VirtualDisplayContainer` / `CompanionDisplayContainer` routing and privacy revocation, `LiveViewService` notification fallback, `YunkaiWorkScheduler` + `BackgroundScheduleService`, and `A2AProviderAdapter` / `YunkaiAgentExtension`.
