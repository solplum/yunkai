# Appearance, theme, and skin

`Settings` exposes two visual dimensions—`设计` (`通透` / `极光`) and `主题` (`跟随系统` / `浅色` / `深色`)—plus `壁纸` controls (`恢复默认` / `选择图片`), persisting choices immediately and surviving cold restarts.

## Sub-features

- `skin-switch` toggles between `通透` (`clear`, wallpaper layer) and `极光` (`aurora`, procedural glow background with inline wallpaper hint).
- `theme-mode-switch` switches `跟随系统`, `浅色`, and `深色`, immediately updating window color mode and skin tokens.
- `theme-persistence` preserves the chosen theme across a cold `aa force-stop` + `aa start`.
- `wallpaper-controls` shows current wallpaper state (`默认` or `自定义`) alongside `恢复默认` and `选择图片`.

## How to get to it (user POV)

- Open the `HistoryDrawer` from `Chat` and tap the gear button `⚙` to open `Settings`.
- Scroll to the `外观` section to interact with `设计`, `主题`, and `壁纸`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Start from `launch --evidence-dir out/verify/<run_id>`.

- **Navigate to Settings appearance.** Run `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-handle`, `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "⚙"`, and `python .agents/skills/verify/scripts/harmony_verify.py expect --text "外观" --text "设计" --text "主题"`. Capture baseline screenshot `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/appearance_baseline.png`.
- **Switch skin to Aurora and back.** Tap `极光` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "极光"`, then assert the aurora-only wallpaper notice appears: `python .agents/skills/verify/scripts/harmony_verify.py expect --text "极光皮肤自带背景光，壁纸仅在「通透」皮肤显示" --out out/verify/<run_id>/appearance_aurora.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/appearance_aurora.png`. Restore `通透` with `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "通透"`.
- **Switch theme to Dark and verify immediate render.** Run `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "深色"`, then capture `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/appearance_dark.png`. Compare dark background/tokens against `appearance_baseline.png`.
- **Verify cold-restart persistence.** Cold-restart the app with `python .agents/skills/verify/scripts/harmony_verify.py launch --evidence-dir out/verify/<run_id>`, reopen `Settings` (`tap --drawer-handle` then `tap --exact --text "⚙"`), and capture `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/appearance_dark_persisted.png`. Confirm the app opens directly in dark mode even when the system theme is light.
- **Restore baseline theme.** Tap `跟随系统` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "跟随系统"` and verify `壁纸` shows `默认` (tap `恢复默认` if needed), then return via `python .agents/skills/verify/scripts/harmony_verify.py key --code Back`.

## Gotchas

- `外观` sits below the `忆枢记忆` section inside the same top card in `Settings`; on smaller viewports, use `swipe --direction up` before `expect` (which has no `--scroll-find` flag) or pass `--scroll-find` to `tap` if `主题` or `壁纸` is below the fold.
- `选择图片` opens the system `PhotoViewPicker` outside the app's bundle; testing custom photo picking requires pre-seeded media in the emulator gallery.
- Always restore `通透` and `跟随系统` at the end of the test so subsequent journeys start from a predictable visual baseline.
